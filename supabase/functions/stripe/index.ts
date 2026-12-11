// Kapuka Food — Stripe card payments (Supabase Edge Function / Deno)
//
// Two routes, both self-authenticating, so the function is deployed with
// --no-verify-jwt and each route checks its own caller:
//
//   POST /intent    the customer app asks for a PaymentSheet client secret.
//                   Authenticated with the shopper's own Supabase JWT; the amount is
//                   read from public.orders, never from the request body.
//   POST /webhook   Stripe tells us a PaymentIntent settled. Verified with the
//                   signing secret; this is the only automated path that sets
//                   payment_status = 'paid' for a card order.
//
// No npm dependency: the two calls this needs (create an intent, verify a signature)
// are a form-encoded POST and one HMAC, so the deploy cannot fail on a package fetch.
// Money never moves on the device — @stripe/stripe-react-native only collects card
// detail and hands it to Stripe against the client secret returned here.

const STRIPE_API = "https://api.stripe.com/v1";
const WEBHOOK_TOLERANCE_SECONDS = 300;
// ZAR is a two-decimal currency: R85.00 is 8500. Stripe rejects a ZAR amount below
// 100, so an order must clear at least R1.00 to be payable by card.
const MINIMUM_AMOUNT_MINOR = 100;

const SUPABASE_URL = (Deno.env.get("SUPABASE_URL") || "").replace(/\/$/, "");
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY") || "";
const STRIPE_SECRET_KEY = Deno.env.get("STRIPE_SECRET_KEY") || "";
const STRIPE_WEBHOOK_SECRET = Deno.env.get("STRIPE_WEBHOOK_SECRET") || "";

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json",
      "access-control-allow-origin": "*",
      "access-control-allow-headers": "content-type,authorization,stripe-signature",
      "access-control-allow-methods": "POST,OPTIONS",
    },
  });
}

// --------------------------------------------------------------- supabase access

async function rest<T>(path: string, init: RequestInit = {}, token?: string): Promise<T> {
  const response = await fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    ...init,
    headers: {
      apikey: SERVICE_KEY,
      authorization: `Bearer ${token || SERVICE_KEY}`,
      "content-type": "application/json",
      prefer: "return=representation",
      ...(init.headers || {}),
    },
  });

  if (!response.ok) {
    throw new Error(`${init.method || "GET"} ${path} -> ${response.status} ${(await response.text()).slice(0, 300)}`);
  }

  if (response.status === 204) return [] as unknown as T;
  const text = await response.text();
  return (text ? JSON.parse(text) : []) as T;
}

// The caller's Supabase access token is checked against the auth service, so a card
// payment can only ever be started for the order the signed-in customer owns.
async function signedInUser(token: string | null): Promise<string | null> {
  if (!token || !ANON_KEY) return null;
  const response = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
    headers: { apikey: ANON_KEY, authorization: `Bearer ${token}` },
  }).catch(() => null);
  if (!response?.ok) return null;
  const body = await response.json().catch(() => null) as { id?: string } | null;
  return body?.id ?? null;
}

// ------------------------------------------------------------------ stripe calls

async function stripeForm(path: string, form: Record<string, string>, idempotencyKey?: string): Promise<Record<string, unknown>> {
  const body = new URLSearchParams();
  Object.entries(form).forEach(([key, value]) => body.append(key, value));

  const response = await fetch(`${STRIPE_API}${path}`, {
    method: "POST",
    headers: {
      authorization: `Bearer ${STRIPE_SECRET_KEY}`,
      "content-type": "application/x-www-form-urlencoded",
      ...(idempotencyKey ? { "idempotency-key": idempotencyKey } : {}),
    },
    body: body.toString(),
  });

  const payload = await response.json().catch(() => ({}) as Record<string, unknown>);
  if (!response.ok) {
    const message = (payload as { error?: { message?: string } }).error?.message || `stripe ${response.status}`;
    throw new Error(message);
  }
  return payload as Record<string, unknown>;
}

async function stripeGet(path: string): Promise<Record<string, unknown>> {
  const response = await fetch(`${STRIPE_API}${path}`, {
    headers: { authorization: `Bearer ${STRIPE_SECRET_KEY}` },
  });
  const payload = await response.json().catch(() => ({}) as Record<string, unknown>);
  if (!response.ok) {
    const message = (payload as { error?: { message?: string } }).error?.message || `stripe ${response.status}`;
    throw new Error(message);
  }
  return payload as Record<string, unknown>;
}

// Signature scheme, as documented by Stripe: the header carries a timestamp and one
// or more hex HMAC-SHA256 digests of "<timestamp>.<raw body>".
async function verifySignature(rawBody: string, header: string | null): Promise<boolean> {
  if (!header || !STRIPE_WEBHOOK_SECRET) return false;

  const parts = Object.fromEntries(
    header.split(",").map((piece) => {
      const idx = piece.indexOf("=");
      return [piece.slice(0, idx).trim(), piece.slice(idx + 1).trim()];
    }),
  ) as Record<string, string>;

  const timestamp = Number(parts.t);
  const digests = (parts.v1 || "").split(",").filter(Boolean);
  if (!Number.isFinite(timestamp) || digests.length === 0) return false;
  if (Math.abs(Date.now() / 1000 - timestamp) > WEBHOOK_TOLERANCE_SECONDS) return false;

  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", encoder.encode(STRIPE_WEBHOOK_SECRET), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const signature = await crypto.subtle.sign("HMAC", key, encoder.encode(`${timestamp}.${rawBody}`));
  const expected = Array.from(new Uint8Array(signature)).map((b) => b.toString(16).padStart(2, "0")).join("");

  return digests.some((candidate) => candidate.toLowerCase() === expected);
}

// ------------------------------------------------------------------ /intent route

type OrderRow = {
  id: string;
  customer_id: string;
  status: string;
  payment_status: string;
  payment_method: string;
  payment_ref: string;
  total: number;
  stripe_payment_intent: string | null;
};

async function createIntent(request: Request): Promise<Response> {
  if (!STRIPE_SECRET_KEY) return json({ error: "STRIPE_SECRET_KEY secret is not set" }, 500);

  const token = (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
  const userId = await signedInUser(token);
  if (!userId) return json({ error: "Sign in before paying by card." }, 401);

  const wanted = await request.json().catch(() => ({})) as { order_id?: string };
  const orderId = String(wanted.order_id || "");
  if (!orderId) return json({ error: "order_id is required" }, 400);

  const orders = await rest<OrderRow[]>(
    `orders?select=id,customer_id,status,payment_status,payment_method,payment_ref,total,stripe_payment_intent&id=eq.${orderId}`,
  );
  const order = orders[0];
  if (!order) return json({ error: "Order not found" }, 404);

  // Ownership is the whole authorisation model here: a stranger's order id earns a 403.
  if (order.customer_id !== userId) return json({ error: "This order is not yours" }, 403);
  if (order.payment_status === "paid") return json({ error: `Order ${order.payment_ref} is already paid.` }, 409);
  if (order.status === "cancelled") return json({ error: "This order was cancelled." }, 409);
  if (order.payment_method !== "card") return json({ error: "This order was placed for cash. Pay on delivery and quote the reference." }, 409);

  const minor = Math.round(Number(order.total) * 100);
  if (!Number.isFinite(minor) || minor < MINIMUM_AMOUNT_MINOR) {
    return json({ error: "Card payments need at least R1.00." }, 400);
  }

  const profile = await rest<Array<{ email: string | null; full_name: string | null }>>(
    `profiles?select=email,full_name&id=eq.${userId}`,
  );

  // Reuse a live intent so a customer backing out of PaymentSheet and trying again
  // does not leave a pile of open PaymentIntents behind.
  if (order.stripe_payment_intent) {
    const existing = await stripeGet(`/payment_intents/${order.stripe_payment_intent}`).catch(() => null);
    const state = String(existing?.status || "");
    if (existing && (state === "requires_payment_method" || state === "requires_confirmation") && existing.client_secret) {
      return json({
        clientSecret: existing.client_secret,
        paymentIntentId: order.stripe_payment_intent,
        amount: minor,
        currency: "zar",
        reused: true,
      });
    }
  }

  const created = await stripeForm(
    "/payment_intents",
    {
      amount: String(minor),
      currency: "zar",
      description: `House of Ox order ${order.payment_ref}`,
      "automatic_payment_methods[enabled]": "true",
      "metadata[order_id]": order.id,
      "metadata[payment_ref]": order.payment_ref,
      ...(profile[0]?.email ? { receipt_email: profile[0].email } : {}),
    },
    // First attempt for this order is idempotent; a replacement intent must not be,
    // otherwise Stripe hands back the expired one forever.
    `${order.id}-${order.stripe_payment_intent ? Date.now() : "first"}`,
  );

  const intentId = String(created.id || "");
  if (!intentId || !created.client_secret) return json({ error: "Stripe did not return a client secret" }, 502);

  await rest(`orders?id=eq.${order.id}`, {
    method: "PATCH",
    body: JSON.stringify({ stripe_payment_intent: intentId }),
  });

  return json({
    clientSecret: String(created.client_secret),
    paymentIntentId: intentId,
    amount: minor,
    currency: "zar",
    reused: false,
  });
}

// ----------------------------------------------------------------- /webhook route

async function webhook(request: Request): Promise<Response> {
  if (!STRIPE_WEBHOOK_SECRET) return json({ error: "STRIPE_WEBHOOK_SECRET secret is not set" }, 500);

  const rawBody = await request.text();
  if (!(await verifySignature(rawBody, request.headers.get("stripe-signature")))) {
    return json({ error: "invalid signature" }, 400);
  }

  const event = JSON.parse(rawBody) as {
    type?: string;
    data?: { object?: Record<string, unknown> };
  };
  const object = (event.data?.object || {}) as Record<string, unknown>;
  const metadata = (object.metadata || {}) as Record<string, string>;
  const orderId = metadata.order_id || "";
  const intentId = String(object.id || "");

  if (!event.type || !orderId) {
    // Answer 200 so Stripe stops retrying an event we cannot act on, but say so in
    // the response body for whoever is reading the logs.
    return json({ handled: false, reason: "no order_id metadata", type: event.type });
  }

  const orders = await rest<Array<Pick<OrderRow, "id" | "payment_status" | "status" | "payment_ref" | "total" | "customer_id"> & { stripe_payment_intent: string | null }>>(
    `orders?select=id,payment_status,status,payment_ref,total,customer_id,stripe_payment_intent&id=eq.${orderId}`,
  );
  const order = orders[0];
  if (!order) return json({ handled: false, reason: "unknown order", order_id: orderId });

  // Never trust the amount in the callback against what we intend to record as paid:
  // an intent for a different sum belongs to something else.
  const intentAmount = Number(object.amount_received ?? object.amount ?? 0);
  const expected = Math.round(Number(order.total) * 100);

  const note = (text: string) =>
    rest("order_events", {
      method: "POST",
      body: JSON.stringify({
        order_id: order.id,
        actor_id: null,
        from_status: order.status,
        to_status: order.status,
        note: text,
      }),
    }).catch(() => undefined);

  if (event.type === "payment_intent.succeeded") {
    if (intentAmount !== expected) {
      return json({ handled: false, reason: "amount mismatch", expected, received: intentAmount, order_id: orderId });
    }
    if (order.payment_status === "paid") return json({ handled: true, reason: "already paid", order_id: orderId });

    // The before-update trigger stamps paid_at and the after-update trigger queues the
    // kitchen email and the rider/customer pushes, so this single write is the whole
    // hand-off; payment is never marked by the client.
    await rest(`orders?id=eq.${order.id}`, {
      method: "PATCH",
      body: JSON.stringify({ payment_status: "paid" }),
    });
    await note(`card payment captured by Stripe (${intentId})`);
    return json({ handled: true, order_id: orderId, payment_status: "paid" });
  }

  if (event.type === "payment_intent.payment_failed") {
    if (order.payment_status === "paid") return json({ handled: true, reason: "already paid" });
    const message = ((object.last_payment_error as { message?: string } | undefined)?.message) || "card declined";
    await rest(`orders?id=eq.${order.id}`, { method: "PATCH", body: JSON.stringify({ payment_status: "failed" }) });
    await note(`card payment failed: ${message}`);
    return json({ handled: true, order_id: orderId, payment_status: "failed" });
  }

  if (event.type === "charge.refunded") {
    if (order.payment_status !== "paid") return json({ handled: true, reason: "nothing to refund" });
    await rest(`orders?id=eq.${order.id}`, { method: "PATCH", body: JSON.stringify({ payment_status: "refunded" }) });
    await note(`refunded through Stripe (${String(object.id || "")})`);
    return json({ handled: true, order_id: orderId, payment_status: "refunded" });
  }

  return json({ handled: false, reason: "unhandled event", type: event.type });
}

// ----------------------------------------------------------------------- routing

async function handle(request: Request): Promise<Response> {
  if (request.method === "OPTIONS") {
    return new Response(null, {
      headers: {
        "access-control-allow-origin": "*",
        "access-control-allow-headers": "content-type,authorization,stripe-signature",
        "access-control-allow-methods": "POST,OPTIONS",
      },
    });
  }

  if (!SUPABASE_URL || !SERVICE_KEY) {
    return json({ error: "SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY missing" }, 500);
  }

  if (request.method !== "POST") {
    return json({ ok: true, routes: { intent: "POST /intent", webhook: "POST /webhook" } });
  }

  const path = new URL(request.url).pathname.replace(/\/$/, "");

  try {
    if (path.endsWith("/webhook")) return await webhook(request);
    if (path.endsWith("/intent")) return await createIntent(request);
    return json({ error: "unknown route; use /intent or /webhook" }, 404);
  } catch (error) {
    return json({ error: String(error).slice(0, 400) }, 502);
  }
}

Deno.serve(handle);
