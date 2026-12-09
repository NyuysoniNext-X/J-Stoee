# Review: Fix Vercel Deployment for TanStack Start SSR

## Evidence Examined

| Item | Source |
|------|--------|
| `vercel.json` | File read directly |
| `api/ssr.js` | File read directly |
| `dist/server/server.js` (last ~20 lines) | File read to confirm export shape |
| Commit message / build log | `git log -1 --format=%B` |
| Changed files | `git show HEAD --stat` |
| `wrangler.jsonc` / `src/server.ts` diff | `git diff HEAD~1 HEAD` (empty — not touched) |
| `package.json` `"type"` | Confirmed `"module"` |

## Requirement Check

### vercel.json
- `"framework": null` ✅ (was `"vite"`)
- `"outputDirectory": "dist/client"` ✅
- Rewrites all `/**` to serverless function ✅ — `"source": "/(.*)"` → `"destination": "/api/ssr"`
- No `"framework": "vite"` ✅
- No rewrite to `/index.html` ✅

### api/ssr.js
- Exists at `api/ssr.js` ✅
- Imports `dist/server/server.js` as default and calls `handler.fetch(...)` ✅
- `dist/server/server.js` default export is `server = createServerEntry({ fetch })` which exposes `.fetch` ✅
- ESM import syntax is compatible with `"type": "module"` in `package.json` ✅

### Protected files
- `wrangler.jsonc` — not in diff ✅
- `src/server.ts` — not in diff ✅
- Commit stat shows only `api/ssr.js` and `vercel.json` changed ✅

### Build evidence (from commit message)
- `npm run build` completed successfully without `CLOUDFLARE=1` ✅
- `dist/client/` produced (938 kB main bundle) ✅
- `dist/server/server.js` produced (68.74 kB) ✅

## Findings

None. All requirements are satisfied, no correctness, security, or data issues were identified within the scope of this change.
