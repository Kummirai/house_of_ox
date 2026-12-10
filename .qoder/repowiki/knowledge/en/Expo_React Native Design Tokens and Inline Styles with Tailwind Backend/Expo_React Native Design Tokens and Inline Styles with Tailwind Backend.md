---
kind: frontend_style
name: Expo/React Native Design Tokens and Inline Styles with Tailwind Backend
category: frontend_style
scope:
    - '**'
source_files:
    - customer/src/theme/colors.ts
    - customer/src/theme/gradients.tsx
    - driver/src/theme/colors.ts
    - driver/src/theme/gradients.tsx
    - admin/src/theme/colors.ts
    - backend/app/globals.css
    - backend/postcss.config.mjs
---

## Approach

The Kapuka platform is composed of three Expo/React Native mobile apps (`customer`, `driver`, `admin`) plus a Next.js backend. Styling is handled differently per layer:

- **Mobile apps (customer, driver, admin):** No CSS-in-JS framework or design system library is used. Each app ships its own `src/theme/colors.ts` token file and uses React Native `StyleSheet` / inline style objects throughout components. The only shared visual primitives are the exported color tokens and, in `customer` and `driver`, a `gradients.tsx` helper.
- **Backend (Next.js):** Uses Tailwind CSS v4 via `@import "tailwindcss"` in `app/globals.css` with a PostCSS plugin (`postcss.config.mjs`). Dark mode is driven by a `prefers-color-scheme` media query.

## Key Files

- `customer/src/theme/colors.ts` — brand palette: `darkGreen`, `green`, `lime`, `lightGreen`, `orange`, `bg`, `white`, `gray.{400,500,600}`, plus `status.*` and `statusBg.*` maps.
- `customer/src/theme/gradients.tsx` — `gradients` object + `GradientBox` and `GradientText` wrappers around `expo-linear-gradient` and `react-native-svg` for gradient text.
- `driver/src/theme/colors.ts` — same core palette as customer, extended with `ink`, `red`, `gray.{100..600}`, `greenLight`, `orangeLight`, `amber`, `amberLight`, `redLight`, `status.*`, `statusBg.*`.
- `driver/src/theme/gradients.tsx` — mirrors customer's gradients, adding `invoiceHeader` and `invoiceAccent`.
- `admin/src/theme/colors.ts` — simplified palette without `status` maps; adds `ink`, `red`, `gray.{100..600}`, `greenLight`, `amberLight`.
- `backend/app/globals.css` — Tailwind import, CSS custom properties `--background` / `--foreground`, `@theme inline` font tokens, dark-mode overrides, `body` font fallback to Arial/Helvetica/sans-serif.
- `backend/postcss.config.mjs` — registers `@tailwindcss/postcss`.

## Architecture & Conventions

**Token-first color system.** All three apps define colors in a single `src/theme/colors.ts` module and import it via `@/theme/colors`. Components reference tokens directly (e.g., `colors.darkGreen`, `colors.bg`, `colors.gray[500]`) rather than hard-coded hex values. This is the sole cross-cutting styling mechanism across the mobile apps.

**No component library.** There is no shared UI kit (no `@expo/ui` usage beyond the dependency being present). Buttons, cards, and inputs are built ad-hoc inside each app's `components/` folder using `StyleSheet.create` or inline styles. For example, `customer/src/components/ui/Button.tsx` and `customer/src/components/auth/Pattern.tsx` are self-contained styled components.

**Gradients as reusable primitives.** `customer` and `driver` expose a `gradients` map keyed by name (`darkGreen`, `lime`, `green`, `red`, `greenSuccess`, `whatsapp`, `bgToWhite`, etc.) and two React components:
- `GradientBox({ gradient, style, children })` — renders an `expo-linear-gradient` with horizontal direction.
- `GradientText({ gradient, children, style })` — overlays an SVG `<LinearGradient>` on top of a zero-opacity `Text` measured via `onLayout`, producing gradient-colored text on all platforms.

**Inline styles dominate.** Component styling is written as JavaScript style objects (often via `StyleSheet.create`), not CSS files. The mobile apps do not import any `.css` files for their screens.

**Responsive strategy.** Mobile apps rely on React Native's layout model (`flexDirection`, `flex`, `marginHorizontal`, `padding`, `width: '100%'`) rather than media queries. The backend uses Tailwind utility classes and a `prefers-color-scheme: dark` block for theme switching.

**Consistent brand palette.** Across `customer`, `driver`, and `admin`, the core green family (`#01312D`, `#3A7717`, `#bff202`, `#72bf00`, `#ea580c`, `#eafde7`) is duplicated verbatim, establishing a unified visual identity despite being defined separately per app.

## Conventions and Constraints

- Color values live exclusively in `src/theme/colors.ts` per app and are imported as `import { colors } from "@/theme/colors"`; raw hex literals are avoided in favor of token references.
- Status semantics use paired `status` (solid) and `statusBg` (tinted background) maps with keys `approved`, `pending`, `rejected`, `notSubmitted` — observed in both `customer` and `driver` themes.
- Gradient usage goes through the named `gradients` map and the `GradientBox` / `GradientText` helpers rather than constructing gradients inline.
- The backend applies Tailwind via `@import "tailwindcss"` in `app/globals.css` and exposes `--color-background` / `--color-foreground` through `@theme inline`.
- Dark mode on the backend is toggled solely through the `prefers-color-scheme: dark` media query setting `--background: #0a0a0a` and `--foreground: #ededed`.
- Font tokens `--font-sans` and `--font-mono` point at `var(--font-geist-sans)` / `var(--font-geist-mono)`; the `body` falls back to `Arial, Helvetica, sans-serif`.
- No global CSS stylesheet exists for the mobile apps — styling is entirely in-component.