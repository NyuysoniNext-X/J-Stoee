# Investigation Report: "Page Not Found" on Deployment

## Summary Answer

The app is a **TanStack Start SSR application** (React + Vite + TanStack Router), but `vercel.json` deploys it as a **static Vite SPA**. This is the root cause. Vercel is serving only static files from `dist/client/` and rewrites all unknown paths to `/index.html` — but `dist/client/` contains **no `index.html`**. That means every request to the app returns Vercel's own 404 page. Even if an `index.html` existed, all server-side rendering (SSR), server functions, and API routes would be broken because the SSR server (`dist/server/server.js`) is never invoked.

---

## Evidence

### 1. Framework: TanStack Start (SSR)

**File:** `package.json`

Key dependencies confirm this is a full-stack SSR app, not a SPA:
- `"@tanstack/react-start": "1.168.61"` — the SSR framework
- `"@tanstack/react-router": "1.170.46"` — file-based router
- `"@cloudflare/vite-plugin": "^1.25.5"` — Cloudflare Workers adapter

**File:** `vite.config.ts`

```ts
tanstackStart({
  server: { entry: "./src/server.ts" },
})
```

TanStack Start's Vite plugin wires up SSR. It produces **two build outputs**:
- `dist/client/` — static assets (JS chunks, CSS, images) only. No `index.html`.
- `dist/server/server.js` — the Node.js/Cloudflare SSR handler that renders every route server-side and serves responses.

**File:** `src/server.ts`

Exports a `fetch(request, env, ctx)` handler — this is a Cloudflare Worker / Node.js server entry point that must receive every HTTP request.

### 2. Build Output Confirms No index.html

The local `dist/client/` directory contains:
```
dist/client/
  assets/      ← JS and CSS chunks
  favicon.jpg
  robots.txt
  (NO index.html)
```

There is no `index.html` anywhere in `dist/`. TanStack Start does not generate one because HTML is rendered on-demand by the SSR server, not from a static shell file.

### 3. vercel.json Is Configured for a Static SPA

**File:** `vercel.json`

```json
{
  "buildCommand": "npm run build",
  "outputDirectory": "dist/client",
  "devCommand": "npm run dev",
  "installCommand": "npm install",
  "framework": "vite",
  "rewrites": [
    {
      "source": "/(.*)",
      "destination": "/index.html"
    }
  ]
}
```

This configuration tells Vercel:
1. Treat this as a plain **Vite SPA** (static file serving).
2. Serve files from `dist/client/`.
3. Rewrite all requests to `/index.html` for client-side routing.

**Problems with this config:**
- `dist/client/` has no `index.html`. The rewrite target doesn't exist → Vercel returns 404 on every route.
- Even if an `index.html` existed, `dist/server/server.js` (the SSR handler that knows about all routes) is never invoked. All server functions and SSR-rendered pages would be broken.
- The `"framework": "vite"` preset is for Vite SPAs, not TanStack Start apps.

### 4. There Is Also a Cloudflare Workers Configuration

**File:** `wrangler.jsonc`

```jsonc
{
  "name": "tanstack-start-app",
  "compatibility_date": "2025-09-24",
  "compatibility_flags": ["nodejs_compat"],
  "main": "src/server.ts"
}
```

**File:** `vite.config.ts`

```ts
const isCloudflare = process.env.CLOUDFLARE === "1";
const cloudflarePlugin = isCloudflare
  ? (await import("@cloudflare/vite-plugin")).cloudflare({ viteEnvironment: { name: "ssr" } })
  : null;
```

The app was originally set up for Cloudflare Workers deployment (`wrangler deploy`), with a flag `CLOUDFLARE=1` to activate the Cloudflare build plugin. The Vercel config appears to have been added separately without updating the deployment strategy to match.

### 5. `.vercel/project.json` Confirms Active Vercel Project

```json
{"projectId":"prj_1TRVy43xXgT7To2IH7jkRjZYnYPp","orgId":"team_J6YhBbhaiXyqrYv6lDWS0tWp","projectName":"j-store"}
```

The app is actively linked to a Vercel project, so the broken `vercel.json` is what gets deployed.

---

## Conclusions

| Issue | Root Cause |
|---|---|
| Every URL returns "page not found" | `vercel.json` rewrites all paths to `/index.html`, which doesn't exist in `dist/client/` |
| SSR routes would not work even with a fix | Vercel is configured as static hosting; `dist/server/server.js` is never called |
| `framework: "vite"` is wrong | TanStack Start is an SSR framework, not a Vite SPA |
| Two deployment targets exist | Cloudflare Workers config (`wrangler.jsonc`) and Vercel config (`vercel.json`) are both present but only one can be the deployment target |

---

## Recommendations

You have two options. Choose one and use it consistently.

---

### Option A: Deploy to Vercel with correct SSR configuration (recommended if you want Vercel)

Replace `vercel.json` with a configuration that invokes the SSR server for all requests. TanStack Start on Vercel requires a Vercel Serverless Function (or Edge Function) wrapping the server entry.

**Replace `vercel.json` with:**

```json
{
  "buildCommand": "npm run build",
  "outputDirectory": "dist/client",
  "installCommand": "npm install",
  "framework": null,
  "functions": {
    "api/ssr.js": {
      "includeFiles": "dist/server/**"
    }
  },
  "rewrites": [
    {
      "source": "/(.*)",
      "destination": "/api/ssr"
    }
  ]
}
```

**Create `api/ssr.js`** (a Vercel Serverless Function that delegates to the built SSR server):

```js
// api/ssr.js
export default async function handler(req, res) {
  const { default: server } = await import('../dist/server/server.js');
  const request = new Request(
    `${req.headers['x-forwarded-proto'] ?? 'https'}://${req.headers.host}${req.url}`,
    {
      method: req.method,
      headers: req.headers,
      body: ['GET', 'HEAD'].includes(req.method) ? undefined : req,
    }
  );
  const response = await server.fetch(request, process.env, {});
  res.status(response.status);
  response.headers.forEach((value, key) => res.setHeader(key, value));
  const body = await response.text();
  res.send(body);
}
```

> **Note:** The TanStack Start team publishes an official Vercel adapter. Check the [TanStack Start docs for Vercel deployment](https://tanstack.com/start/latest/docs/framework/react/hosting) for the current recommended adapter, as the exact integration details may have changed since the version in use (`1.168.61`).

---

### Option B: Deploy to Cloudflare Workers (the platform the app was originally designed for)

The `wrangler.jsonc` and `vite.config.ts` Cloudflare plugin code show this was the original target. This requires no `vercel.json` changes:

1. Set `CLOUDFLARE=1` during the build so the Cloudflare Vite plugin activates:
   ```
   CLOUDFLARE=1 npm run build
   ```
2. Deploy with Wrangler:
   ```
   npx wrangler deploy
   ```
3. Remove or ignore `vercel.json` to avoid confusion.

This is the lower-effort path since the Cloudflare adapter is already installed (`@cloudflare/vite-plugin`) and configured.

---

### What NOT to do

Do not add just an `index.html` to `public/`. That would make the rewrite target exist but it still would not invoke the SSR server — authenticated routes, server functions, and dynamic pages would all break.
