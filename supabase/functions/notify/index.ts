// Kapuka Food — outbound message sender (Supabase Edge Function / Deno)
//
// Drains public.outbound: Brevo for transactional email, Expo Push for devices.
// Called two ways:
//   1. by the pg_net trigger in migrations 0015 and 0019 as soon as an order event lands;
//   2. by hand, or by pg_cron, to retry whatever is still pending.
//
// The route is intentionally unauthenticated: this function only ever sends
// messages that the database has already queued, and it builds every recipient and
// amount by reading the project's own tables. Calling it repeatedly cannot send a
// message that was not already earned by an order event; the 4-second floor below is
// what stops it from being used as a hammer.
//
// Secrets (never stored in the database): BREVO_API_KEY, and the Supabase-managed
// SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY every function already receives.

type OutboundRow = {
  id: number;
  event: string;
  order_id: string | null;
  payload: Record<string, unknown>;
  attempts: number;
};

type Config = {
  send_enabled: boolean;
  kitchen_email: string | null;
  sender_name: string;
  sender_email: string | null;
};

const BREVO_ENDPOINT = "https://api.brevo.com/v3/smtp/email";
const EXPO_PUSH_ENDPOINT = "https://exp.host/--/api/v2/push/send";
const MAX_ATTEMPTS = 5;
const MIN_SECONDS_BETWEEN_RUNS = 4;

const SUPABASE_URL = (Deno.env.get("SUPABASE_URL") || "").replace(/\/$/, "");
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
const BREVO_KEY = Deno.env.get("BREVO_API_KEY") || "";

let lastDrainAt = 0;

// ---------------------------------------------------------------- http plumbing

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json",
      "access-control-allow-origin": "*",
    },
  });
}

// ------------------------------------------------------------------ data access

async function rest<T>(
  path: string,
  init: RequestInit = {},
): Promise<T> {
  const response = await fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    ...init,
    headers: {
      apikey: SERVICE_KEY,
      authorization: `Bearer ${SERVICE_KEY}`,
      "content-type": "application/json",
      prefer: "return=representation",
      ...(init.headers || {}),
    },
  });

  if (!response.ok) {
    throw new Error(`${init.method || "GET"} ${path} -> ${response.status} ${(await response.text()).slice(0, 300)}`);
  }

  if (response.status === 204) return [] as unknown as T;
  return (await response.json()) as T;
}

async function loadConfig(): Promise<Config> {
  const rows = await rest<Array<Record<string, unknown>>>("notify_config?select=*&id=eq.1");
  const row = rows[0] || {};
  return {
    send_enabled: row.send_enabled === true,
    kitchen_email: typeof row.kitchen_email === "string" && row.kitchen_email ? row.kitchen_email : null,
    sender_name: typeof row.sender_name === "string" && row.sender_name ? row.sender_name : "House of Ox",
    sender_email: typeof row.sender_email === "string" && row.sender_email ? row.sender_email : null,
  };
}

// ------------------------------------------------------------------------ senders

async function sendEmail(opts: {
  to: string;
  subject: string;
  html: string;
  senderName: string;
  senderEmail: string;
  tag: string;
}): Promise<void> {
  const response = await fetch(BREVO_ENDPOINT, {
    method: "POST",
    headers: { "api-key": BREVO_KEY, "content-type": "application/json", accept: "application/json" },
    body: JSON.stringify({
      sender: { name: opts.senderName, email: opts.senderEmail },
      to: [{ email: opts.to }],
      subject: opts.subject,
      htmlContent: opts.html,
      tags: [`kapuka-${opts.tag}`],
    }),
  });

  if (!response.ok) {
    const detail = (await response.text()).slice(0, 240);
    throw new Error(`brevo ${response.status}: ${detail}`);
  }
}

type PushMessage = {
  to: string;
  title: string;
  body: string;
  data: Record<string, unknown>;
  badge: number;
  sound: string;
  channelId?: string;
  // Android replaces an already-displayed notification that carries the same tag; iOS does the
  // same with collapseId. Order milestones set both, so each new status replaces the previous
  // one in the tray instead of stacking six notifications for one order.
  tag?: string;
  collapseId?: string;
  // Which app the token came from, and therefore which Expo project owns it. Used only to split
  // the batch below — it never reaches Expo.
  app?: string;
};

// The wire form, with the routing label removed.
function pushBody(m: PushMessage): Record<string, unknown> {
  const body: Record<string, unknown> = {
    to: m.to,
    title: m.title,
    body: m.body,
    data: m.data,
    badge: m.badge,
    sound: m.sound,
  };
  if (m.channelId) body.channelId = m.channelId;
  if (m.tag) body.tag = m.tag;
  if (m.collapseId) body.collapseId = m.collapseId;
  return body;
}

async function sendGroup(messages: Array<PushMessage>): Promise<Array<{ ok: boolean; error?: string; token?: string }>> {
  const response = await fetch(EXPO_PUSH_ENDPOINT, {
    method: "POST",
    headers: { "content-type": "application/json", accept: "application/json" },
    body: JSON.stringify(messages.map(pushBody)),
  });

  type ExpoTicket =
    | { status: string; message?: string; error?: string; details?: { error?: string } }
    | null;

  const envelope = await response.json().catch(() => null) as
    | { data?: Array<ExpoTicket> | ExpoTicket }
    | null;

  if (!response.ok || !envelope?.data) {
    const reason = `expo ${response.status} (${messages[0].app || "?"})`;
    return messages.map(() => ({ ok: false, error: reason }));
  }

  // Expo reports the machine-readable code in details.error; the top-level `message` is
  // prose. Reading only `error` hid the real reason behind a generic "not-delivered", so
  // DeviceNotRegistered was never recognised and dead tokens were never pruned.
  const tickets = Array.isArray(envelope.data) ? envelope.data : [envelope.data];

  return messages.map((message, index) => {
    const item = tickets[index];
    if (item && item.status === "ok") return { ok: true, token: message.to };
    const error = item?.details?.error || item?.error || item?.message || "not-delivered";
    return { ok: false, error, token: message.to };
  });
}

// The three apps are three separate EAS projects, and Expo rejects an entire request whose batch
// mixes experiences with PUSH_TOO_MANY_EXPERIENCE_IDS. Events addressed to a rider and the
// kitchen at once therefore used to deliver nothing to either, so the batch is split by owning
// app and each group gets its own call. Expo still reports each ticket separately within one.
async function sendPushes(messages: Array<PushMessage>): Promise<Array<{ ok: boolean; error?: string; token?: string }>> {
  if (messages.length === 0) return [];

  const groups = new Map<string, Array<PushMessage>>();
  for (const message of messages) {
    const key = message.app || "";
    const group = groups.get(key);
    if (group) group.push(message);
    else groups.set(key, [message]);
  }

  const outcomes: Array<{ ok: boolean; error?: string; token?: string }> = [];
  for (const group of groups.values()) {
    outcomes.push(...(await sendGroup(group)));
  }
  return outcomes;
}

// A token the push service rejects for good has to go, otherwise every later event
// wastes a request on a device that no longer exists.
async function pruneDeadTokens(tokens: Array<string>): Promise<void> {
  if (tokens.length === 0) return;
  await rest(`device_tokens?token=in.(${tokens.map(encodeURIComponent).join(",")})`, { method: "DELETE" });
}

// ------------------------------------------------------------------- content bits

const ZAR = (value: unknown): string => `R${Number(value ?? 0).toFixed(2)}`;
const shortRef = (row: OutboundRow): string =>
  typeof row.payload.payment_ref === "string" && row.payload.payment_ref
    ? row.payload.payment_ref
    : (row.order_id || "").slice(0, 8).toUpperCase();

// Same shape the apps print (0018_daily_ticket.sql): #001, restarting every 05:00.
const ticketOf = (ticket: unknown): string | null =>
  ticket == null ? null : `#${String(Number(ticket)).padStart(3, "0")}`;

type OrderFacts = {
  ref: string;
  // The number the kitchen, the rider and the customer all see in their app. Payment
  // messages keep quoting `ref`, because that is the reference the cash float is keyed on.
  ticket: string;
  total: number;
  lines: Array<{ name: string; quantity: number }>;
  address: string;
  notes: string;
  customerName: string;
  customerPhone: string;
  // The rider's name, when the event carries one. Milestone pushes name the person heading
  // to the customer's door rather than saying "a rider".
  driverName: string;
  placedAt: string;
};

async function loadOrderFacts(row: OutboundRow): Promise<OrderFacts> {
  const orders = await rest<Array<Record<string, unknown>>>(
    `orders?select=payment_ref,ticket,total,delivery_address,notes,placed_at,payment_status&id=eq.${row.order_id}`,
  );
  const order = orders[0] || {};

  const lines = await rest<Array<{ name: string; quantity: number }>>(
    `order_items?select=name,quantity&order_id=eq.${row.order_id}&order=name.asc`,
  );

  const customerId = typeof row.payload.customer_id === "string" ? row.payload.customer_id : "";
  let people: Array<{ full_name: string | null; phone: string | null }> = [];
  if (customerId) {
    people = await rest(`profiles?select=full_name,phone&id=eq.${customerId}`);
  }

  const driverId = typeof row.payload.driver_id === "string" ? row.payload.driver_id : "";
  let driverName = "";
  if (driverId) {
    const riders = await rest<Array<{ full_name: string | null }>>(
      `profiles?select=full_name&id=eq.${driverId}`,
    );
    driverName = String(riders[0]?.full_name || "").trim();
  }

  const ref =
    typeof order.payment_ref === "string" && order.payment_ref ? order.payment_ref : shortRef(row);

  return {
    // A row placed before 0018 was applied has no ticket, so fall back to the reference
    // every surface quoted until then.
    ticket: ticketOf(order.ticket) ?? ref,
    ref,
    total: Number(order.total ?? row.payload.total ?? 0),
    lines,
    address: String(order.delivery_address ?? ""),
    notes: String(order.notes ?? ""),
    customerName: String(people[0]?.full_name || "the customer"),
    customerPhone: String(people[0]?.phone || ""),
    driverName,
    placedAt: String(order.placed_at ?? ""),
  };
}

function shell(title: string, intro: string, rows: Array<[string, string]>, note: string): string {
  const table = rows
    .map(
      ([label, value]) =>
        `<tr><td style="padding:6px 0;color:#6b7280;font-size:13px;">${label}</td>` +
        `<td style="padding:6px 0;text-align:right;font-size:13px;color:#111827;">${value}</td></tr>`,
    )
    .join("");

  return [
    `<div style="font-family:-apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;max-width:520px;margin:0 auto;color:#111827;">`,
    `<div style="background:#0d0d0d;color:#f5c518;padding:16px 20px;border-radius:12px 12px 0 0;font-size:17px;font-weight:700;">${title}</div>`,
    `<div style="border:1px solid #e5e7eb;border-top:0;border-radius:0 0 12px 12px;padding:18px 20px;">`,
    `<p style="margin:0 0 14px;font-size:14px;line-height:1.5;">${intro}</p>`,
    `<table style="width:100%;border-collapse:collapse;">${table}</table>`,
    `<p style="margin:16px 0 0;font-size:12px;color:#6b7280;">${note}</p>`,
    `</div></div>`,
  ].join("");
}

// --------------------------------------------------------------------- recipients

async function emailsFor(config: Config, ids: { customer?: string; driver?: string }): Promise<Array<{ address: string; kind: string }>> {
  const out: Array<{ address: string; kind: string }> = [];

  const kitchen = config.kitchen_email;
  if (kitchen) {
    out.push({ address: kitchen, kind: "kitchen" });
  } else {
    const admins = await rest<Array<{ email: string | null }>>("profiles?select=email&role=eq.admin&email=not.is.null");
    admins.forEach((a) => a.email && out.push({ address: a.email, kind: "kitchen" }));
  }

  const wanted: Array<[string | undefined, string]> = [
    [ids.customer, "customer"],
    [ids.driver, "driver"],
  ];

  for (const [id, kind] of wanted) {
    if (!id) continue;
    const rows = await rest<Array<{ email: string | null }>>(`profiles?select=email&id=eq.${id}&email=not.is.null`);
    const email = rows[0]?.email;
    if (email) out.push({ address: email, kind });
  }

  const seen = new Set<string>();
  return out.filter((entry) => {
    if (seen.has(entry.address)) return false;
    seen.add(entry.address);
    return true;
  });
}

async function tokensFor(
  apps: Array<string>,
  userIds: Array<string> | "any",
): Promise<Array<{ token: string; platform: string; app: string }>> {
  const appFilter = `app=in.(${apps.join(",")})`;
  const owners = (userIds === "any" ? [] : userIds.filter(Boolean));
  if (userIds !== "any" && owners.length === 0) return [];
  const who = owners.length ? `&user_id=in.(${owners.join(",")})` : "";
  return rest<Array<{ token: string; platform: string; app: string }>>(
    `device_tokens?select=token,platform,app&${appFilter}${who}`,
  );
}

// Riders who are not online are not going to collect anything, so a ready order goes
// to the online set — and to everyone if nobody has marked themselves online, because
// an unpicked-up job is worse than a noisy notification.
async function riderTokens(): Promise<Array<{ token: string; platform: string; app: string }>> {
  const online = await rest<Array<{ id: string }>>("drivers?select=id&is_online=eq.true").catch(() => []);
  if (online.length === 0) return tokensFor(["driver"], "any");
  return tokensFor(["driver"], online.map((d) => d.id));
}


// The six moments the customer app promises an order is moving: confirmed, ready, assigned,
// en route, arrived, delivered. One device, the order it belongs to, and the channel that app
// already registers — so no new channel id and no rebuilt binary. Push only: an order that fires
// six emails is an order nobody reads.
async function milestonePush(
  row: OutboundRow,
  title: string,
  body: string,
  // Arrived and delivered open the map rather than the receipt: the live tracker is where the
  // customer sees the rider outside and, once delivered, the rating card. The rest of the
  // milestones keep landing on the order so the line of the day reads top to bottom.
  screen: "order" | "tracking" = "order",
): Promise<Array<PushMessage>> {
  const customerId = typeof row.payload.customer_id === "string" ? row.payload.customer_id : "";
  if (!customerId) return [];

  const tokens = await tokensFor(["customer"], [customerId]);
  // One tray slot per order: confirmed → ready → assigned → en route → arrived → delivered all
  // share this key, so the latest status replaces the one before it on both platforms.
  const key = `order-${row.order_id}`;
  return tokens.map((t) => ({
    to: t.token,
    title,
    body,
    data: { order_id: row.order_id, screen },
    badge: 1,
    sound: "default",
    app: t.app,
    channelId: t.platform === "android" ? "orders" : undefined,
    tag: key,
    collapseId: key,
  }));
}

// Empty for a collection order, which is how the copy below knows not to promise a doorstep.
const isDelivery = (facts: OrderFacts): boolean => Boolean(facts.address.trim());

// ------------------------------------------------------------------------ per row


type Plan = {
  emails: Array<{ to: string; subject: string; html: string }>;
  pushes: Array<PushMessage>;
};

async function build(row: OutboundRow, config: Config): Promise<{ plan: Plan; skip?: string }> {
  const plan: Plan = { emails: [], pushes: [] };
  const facts = row.order_id ? await loadOrderFacts(row) : null;
  const ref = facts ? facts.ref : shortRef(row);
  // Staff and riders are addressed by the ticket; money messages still quote `ref`.
  const ticket = facts ? facts.ticket : ref;
  const customerId = typeof row.payload.customer_id === "string" ? row.payload.customer_id : undefined;
  const driverId = typeof row.payload.driver_id === "string" ? row.payload.driver_id : undefined;

  if (row.event === "order_created" && facts) {
    const recipients = await emailsFor(config, {});
    plan.emails = recipients.map((entry) => ({
      to: entry.address,
      subject: `New order ${ticket} — ${ZAR(facts.total)}`,
      html: shell(
        `New order · ${ticket}`,
        `${facts.customerName} placed an order for ${ZAR(facts.total)} (${facts.lines.reduce((n, l) => n + l.quantity, 0)} items).`,
        [
          ["Kitchen ticket", ticket],
          ["Reference", ref],
          ["Total", ZAR(facts.total)],
          ...facts.lines.slice(0, 12).map((l): [string, string] => [`${l.quantity} × ${l.name}`, ""]),
          ["Deliver to", facts.address || "pickup"],
          ["Phone", facts.customerPhone || "not given"],
          ...(facts.notes ? [["Note", facts.notes] as [string, string]] : []),
        ],
        "Reply to this message if the reference is not in the admin queue.",
      ),
    }));
    const adminTokens = await tokensFor(["admin"], "any");
    plan.pushes = adminTokens.map((t) => ({
      to: t.token,
      title: `New order · ${ticket}`,
      body: `${ZAR(facts.total)} · ${facts.customerName}`,
      data: { order_id: row.order_id, screen: "order" },
      badge: 1,
      sound: "default",
      app: t.app,
      channelId: t.platform === "android" ? "orders" : undefined,
    }));
  }

  if (row.event === "payment_paid" && facts) {
    const method = row.payload.payment_method === "card" ? "Card payment confirmed" : "Cash collected";
    const recipients = await emailsFor(config, { customer: customerId });
    const kitchenOnly = recipients.filter((r) => r.kind !== "customer");
    const customerOnes = recipients.filter((r) => r.kind === "customer");

    plan.emails = [
      ...kitchenOnly.map((entry) => ({
        to: entry.address,
        subject: `${method} for ${ref} — ${ZAR(facts.total)}`,
        html: shell(
          `Payment in · ${ref}`,
          `${method}. The order is ready to move on the line.`,
          [
            ["Reference", ref],
            ["Amount", ZAR(facts.total)],
            ["Customer", facts.customerName],
            ["Deliver to", facts.address || "pickup"],
          ],
          "Mark it confirmed in the admin app so the kitchen queue and the rider board stay in step.",
        ),
      })),
      ...customerOnes.map((entry) => ({
        to: entry.address,
        subject: `Payment received · ${ref}`,
        html: shell(
          `Thank you · ${ref}`,
          `We've received your payment of ${ZAR(facts.total)}, and our kitchen has started preparing your order. Thank you for ordering with us.`,
          [["Reference", ref], ["Amount", ZAR(facts.total)], ["Deliver to", facts.address || "pickup"]],
          `Quote ${ref} if you need to ask us anything about this order.`,
        ),
      })),
    ];

    const pushTokens = [
      ...(await tokensFor(["admin"], "any")),
      ...(customerId ? await tokensFor(["customer"], [customerId]) : []),
    ];
    plan.pushes = pushTokens.map((t) => ({
      to: t.token,
      title: `Payment received · ${ref}`,
      body: t.app === "customer"
        ? `Thank you — your payment of ${ZAR(facts.total)} is received. We're preparing your order now.`
        : `${ZAR(facts.total)} in for ${facts.customerName}.`,
      data: { order_id: row.order_id, screen: "order" },
      badge: 1,
      sound: "default",
      app: t.app,
      channelId: t.platform === "android" ? "orders" : undefined,
      // The customer's payment note belongs to the same order thread, so the next milestone
      // replaces it instead of leaving a second card behind.
      ...(t.app === "customer"
        ? { tag: `order-${row.order_id}`, collapseId: `order-${row.order_id}` }
        : {}),
    }));
  }

  if (row.event === "order_confirmed" && facts) {
    plan.pushes = await milestonePush(
      row,
      `Confirmed · ${ticket}`,
      isDelivery(facts)
        ? "Your order is confirmed. Our kitchen is preparing it now — thank you for ordering with us."
        : "Your order is confirmed. We'll let you know when it's ready to collect — thank you for ordering with us.",
    );
  }

  if (row.event === "order_ready" && facts) {
    const riders = await riderTokens();
    const jobTitle = `Ready for pickup · ${ticket}`;
    // No money in a job alert: what a rider wins is the delivery fee plus whatever the customer
    // tips, and both are only known after the bag is claimed. The line count and the address are
    // what decide whether to take it.
    const jobItems = facts.lines.reduce((n, l) => n + l.quantity, 0);
    plan.pushes = [
      ...riders.map((t) => ({
        to: t.token,
        title: jobTitle,
        body: `${jobItems} item${jobItems === 1 ? "" : "s"} · ${facts.address || "pickup"} · tap to take the job`,
        data: { order_id: row.order_id, screen: "board" },
        badge: 1,
        sound: "default",
        app: t.app,
        channelId: t.platform === "android" ? "jobs" : undefined,
      })),
      // The same moment reads two ways: a job the rider can win, and news to the customer that
      // the bag exists. sendPushes splits them into separate Expo calls by owning app.
      ...(await milestonePush(
        row,
        `Ready · ${ticket}`,
        isDelivery(facts)
          ? "Good news — your order is ready. We're assigning a rider to bring it to you."
          : "Good news — your order is ready for collection.",
      )),
    ];

    const recipients = await emailsFor(config, {});
    plan.emails = recipients
      .filter((r) => r.kind !== "customer")
      .map((entry) => ({
        to: entry.address,
        subject: `${ref} is ready for dispatch`,
        html: shell(
          `Ready for dispatch · ${ref}`,
          "The order is finished and waiting for a rider.",
          [["Reference", ref], ["Total", ZAR(facts.total)], ["Deliver to", facts.address || "pickup"]],
          "Assign a rider in the admin app, or leave it on the board for a driver to claim.",
        ),
      }));
  }

  if (row.event === "rider_assigned" && facts) {
    const who = facts.driverName || "Your rider";
    plan.pushes = await milestonePush(
      row,
      `Rider assigned · ${ticket}`,
      `${who} will be bringing your order. We'll let you know as soon as they set off.`,
    );
  }

  if (row.event === "rider_enroute" && facts) {
    const who = facts.driverName || "Your rider";
    plan.pushes = await milestonePush(
      row,
      `On the way · ${ticket}`,
      `${who} is on the way with your order. We'll let you know when they arrive.`,
    );
  }

  if (row.event === "rider_arrived" && facts) {
    const who = facts.driverName || "Your rider";
    plan.pushes = await milestonePush(
      row,
      `Arrived · ${ticket}`,
      isDelivery(facts)
        ? `${who} has arrived with your order. Tap to view the map or give them a call.`
        : `${who} is outside the kitchen with your order.`,
      "tracking",
    );
  }

  if (row.event === "trip_completed" && facts) {
    const fee = Number(row.payload.delivery_fee ?? 0);
    const tip = Number(row.payload.tip ?? 0);
    const earned = fee + tip;

    // "Last 24 hours" instead of "today": the server clock is UTC and riders work in
    // local time, so a day boundary would either understate or overstate the number.
    const since = new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString();
    const recent = driverId
      ? await rest<Array<{ delivery_fee: number; tip: number }>>(
          `orders?select=delivery_fee,tip&driver_id=eq.${driverId}&status=eq.delivered&delivered_at=gte.${since}`,
        )
      : [];
    const recentTotal = recent.reduce((sum, o) => sum + Number(o.delivery_fee ?? 0) + Number(o.tip ?? 0), 0);

    const recipients = (await emailsFor(config, { driver: driverId })).filter((r) => r.kind === "driver");
    plan.emails = recipients.map((entry) => ({
      to: entry.address,
      subject: `Trip paid out · ${ref} — ${ZAR(earned)}`,
      html: shell(
        `Delivery complete · ${ref}`,
        "Thank you for completing this delivery. Here is what the kitchen owes you for the trip.",
        [
          ["Reference", ref],
          ["Delivery fee", ZAR(fee)],
          ["Tip", ZAR(tip)],
          ["This trip", ZAR(earned)],
          ["Last 24 hours", `${ZAR(recentTotal)} across ${recent.length} delivery${recent.length === 1 ? "" : "s"}`],
        ],
        "Cash tips stay in your hands and are not counted here. Payment runs follow the schedule you agreed with the kitchen.",
      ),
    }));

    const riderTokens = driverId ? await tokensFor(["driver"], [driverId]) : [];
    plan.pushes = [
      ...riderTokens.map((t) => ({
        to: t.token,
        title: `Trip complete · ${ref}`,
        body: `${ZAR(earned)} earned (fee ${ZAR(fee)} + tip ${ZAR(tip)})`,
        data: { order_id: row.order_id, screen: "earnings" },
        badge: 1,
        sound: "default",
        app: t.app,
        channelId: t.platform === "android" ? "earnings" : undefined,
      })),
      ...(await milestonePush(
        row,
        `Delivered · ${ticket}`,
        isDelivery(facts)
          ? `${facts.driverName || "Your rider"} has delivered your order. Thank you for ordering with us — tap to rate your delivery.`
          : "Your order has been collected. Thank you for ordering with us — tap to rate your order.",
        "tracking",
      )),
    ];
  }

  if (row.event === "order_cancelled" && facts) {
    const recipients = await emailsFor(config, {});
    plan.emails = recipients
      .filter((r) => r.kind !== "customer")
      .map((entry) => ({
        to: entry.address,
        subject: `Cancelled · ${ref}`,
        html: shell(
          `Order cancelled · ${ref}`,
          "This order is off the line. Stop work on it and put anything already paid back through the admin app.",
          [["Reference", ref], ["Total", ZAR(facts.total)], ["Payment", String(row.payload.payment_status ?? "pending")]],
          "The customer can re-order from the app when they are ready.",
        ),
      }));

    const targets = driverId
      ? [
          ...(await tokensFor(["driver"], [driverId])),
          ...(await tokensFor(["admin"], "any")),
        ]
      : await tokensFor(["admin"], "any");
    plan.pushes = targets.map((t) => ({
      to: t.token,
      title: `Cancelled · ${ticket}`,
      body: t.app === "driver" ? "Your job was cancelled by the kitchen." : `${ticket} was cancelled.`,
      data: { order_id: row.order_id, screen: "board" },
      badge: 1,
      sound: "default",
      app: t.app,
      channelId: t.platform === "android" ? (t.app === "driver" ? "jobs" : "orders") : undefined,
    }));
  }

  // A chat line is not a receipt, so it gets no email: the thread is in the app and the
  // push is only there to pull whoever is away back into it. One recipient, on the other
  // side of the order, and the message's own text as the body — nothing is invented here.
  if (row.event === "order_message") {
    const to = typeof row.payload.to === "string" ? row.payload.to : "";
    const fromKind = row.payload.from_kind === "driver" ? "driver" : "customer";
    const fromName = typeof row.payload.from_name === "string" ? row.payload.from_name.trim() : "";
    const snippet = typeof row.payload.body === "string" ? row.payload.body.trim() : "";
    if (!to || !snippet) return { plan, skip: "message had no recipient or no text" };

    const who = fromName || (fromKind === "driver" ? "Your rider" : "Your customer");
    const tokens = await tokensFor([fromKind === "driver" ? "customer" : "driver"], [to]);
    plan.pushes = tokens.map((t) => ({
      to: t.token,
      title: `${who} · ${ticket}`,
      body: snippet,
      data: { order_id: row.order_id, screen: "chat" },
      badge: 1,
      sound: "default",
      app: t.app,
      channelId: t.platform === "android" ? "messages" : undefined,
    }));
  }

  if (plan.emails.length === 0 && plan.pushes.length === 0) {
    return { plan, skip: "no recipients configured for this event" };
  }

  return { plan };
}

// -------------------------------------------------------------------------- drain

async function drain(limit: number): Promise<Response> {
  const config = await loadConfig();

  if (!config.send_enabled) {
    return json({ status: "disabled", hint: "public.notify_config.send_enabled is false" });
  }

  const due = await rest<Array<Record<string, unknown>>>(
    `outbound?select=id,event,order_id,payload,attempts&status=eq.pending&next_attempt_at=lte.${new Date().toISOString()}` +
      `&order=created_at.asc&limit=${limit}`,
  );

  if (due.length === 0) {
    return json({ status: "idle", sent: 0, pending: 0 });
  }

  const results: Array<{ id: number; event: string; outcome: string; error?: string }> = [];

  for (const raw of due) {
    const row: OutboundRow = {
      id: Number(raw.id),
      event: String(raw.event),
      order_id: (raw.order_id as string) ?? null,
      payload: (raw.payload as Record<string, unknown>) || {},
      attempts: Number(raw.attempts ?? 0),
    };

    const attempts = row.attempts + 1;
    let patch: Record<string, unknown>;

    try {
      // Mail is optional, devices are not. Both conditions used to throw before the row was
      // even built, so a project without a Brevo key retried every event five times, marked
      // it failed, and never delivered the push that was queued alongside it.
      // Held as a local rather than read off `config` inside the loop: the sender address is
      // nullable, and a const narrowed by the check below is what proves it to the compiler.
      const senderEmail = config.sender_email && BREVO_KEY ? config.sender_email : null;

      const { plan, skip } = await build(row, config);
      if (skip) {
        patch = { status: "skipped", attempts, last_error: skip, sent_at: new Date().toISOString() };
      } else {
        const errors: Array<string> = [];

        if (senderEmail) {
          for (const mail of plan.emails) {
            try {
              await sendEmail({
                to: mail.to,
                subject: mail.subject,
                html: mail.html,
                senderName: config.sender_name,
                senderEmail,
                tag: row.event,
              });
            } catch (error) {
              errors.push(String(error));
            }
          }
        }

        const dead: Array<string> = [];
        if (plan.pushes.length > 0) {
          // One call per owning app; Expo reports each ticket separately within them.
          const outcomes = await sendPushes(plan.pushes);
          outcomes.forEach((outcome) => {
            if (!outcome.ok) {
              errors.push(outcome.error || "push failed");
              if (outcome.error === "DeviceNotRegistered" && outcome.token) dead.push(outcome.token);
            }
          });
        }

        await pruneDeadTokens(dead);

        patch = errors.length
          ? {
              // Anything that failed gets retried until MAX_ATTEMPTS, then left as
              // 'failed' so an operator can see it in the queue.
              status: attempts >= MAX_ATTEMPTS ? "failed" : "pending",
              attempts,
              last_error: errors.slice(0, 3).join(" | ").slice(0, 400),
              next_attempt_at: new Date(Date.now() + Math.min(3600, 60 * 2 ** attempts) * 1000).toISOString(),
            }
          : { status: "sent", attempts, sent_at: new Date().toISOString(), last_error: null };
      }
    } catch (error) {
      patch = {
        status: attempts >= MAX_ATTEMPTS ? "failed" : "pending",
        attempts,
        last_error: String(error).slice(0, 400),
        next_attempt_at: new Date(Date.now() + Math.min(3600, 60 * 2 ** attempts) * 1000).toISOString(),
      };
    }

    await rest(`outbound?id=eq.${row.id}`, { method: "PATCH", body: JSON.stringify(patch) });
    results.push({
      id: row.id,
      event: row.event,
      outcome: String(patch.status),
      error: patch.last_error ? String(patch.last_error) : undefined,
    });
  }

  return json({ status: "drained", processed: results.length, results });
}

async function inspect(): Promise<Response> {
  const config = await loadConfig().catch(() => null);
  const counts = await rest<Array<{ status: string; count: number }>>(
    "outbound?select=status,count&group_by=status",
  ).catch(() => []);
  const tally: Record<string, number> = {};
  counts.forEach((row) => {
    tally[row.status] = row.count;
  });

  return json({
    secrets: {
      // Values are never returned — only whether they exist.
      supabase: Boolean(SUPABASE_URL && SERVICE_KEY),
      brevo: Boolean(BREVO_KEY),
    },
    database: {
      send_enabled: config?.send_enabled ?? false,
      sender_email: Boolean(config?.sender_email),
      kitchen_email: config?.kitchen_email ?? "falls back to admin profiles",
      queue: tally,
    },
  });
}

async function handle(request: Request): Promise<Response> {
  if (request.method === "OPTIONS") {
    return new Response(null, {
      headers: {
        "access-control-allow-origin": "*",
        "access-control-allow-headers": "content-type,authorization",
        "access-control-allow-methods": "GET,POST,OPTIONS",
      },
    });
  }

  if (!SUPABASE_URL || !SERVICE_KEY) {
    return json({ error: "SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY missing" }, 500);
  }

  if (request.method === "GET") {
    return await inspect();
  }

  if (request.method !== "POST") {
    return json({ error: "use POST to drain or GET to inspect" }, 405);
  }

  const url = new URL(request.url);
  const now = Date.now();
  const forced = url.searchParams.get("force") === "1";
  if (!forced && now - lastDrainAt < MIN_SECONDS_BETWEEN_RUNS * 1000) {
    return json({ status: "throttled", retry_in_ms: MIN_SECONDS_BETWEEN_RUNS * 1000 - (now - lastDrainAt) }, 200);
  }
  lastDrainAt = now;

  const body = await request.json().catch(() => ({})) as { limit?: number };
  const limit = Math.min(25, Math.max(1, Number(body.limit ?? 10)));

  try {
    return await drain(limit);
  } catch (error) {
    return json({ error: String(error).slice(0, 400) }, 502);
  }
}

Deno.serve(handle);
