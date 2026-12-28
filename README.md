# Rami

A mobile-friendly EPUB reader that lets you highlight a passage and start an AI conversation about it, seeded with the book's metadata, your chapter and position, and the surrounding text. Conversations persist per book, and a rolling per-book memory makes new chats aware of what you've already discussed.

Built as a PWA: installable on Android, works offline, stores everything locally in IndexedDB.

Chat works for every visitor with no signup and no API key: by default, requests go through a Cloudflare Worker that holds an OpenRouter key server-side. On a desktop browser, a reader can instead pair their own Claude Code or Codex through a local bridge ([docs/agent-bridge.md](docs/agent-bridge.md)). Three public-domain books seed the default library (Melville's Moby Dick, Nietzsche's The Genealogy of Morals and the King James Bible), so a first-time visitor has something to read immediately.

## Status

Milestones M1 to M5 of the original plan are implemented and verified end to end against Project Gutenberg's Moby Dick. Goals, constraints and design decisions are in [`docs/architecture.md`](docs/architecture.md).

| Milestone     | What works                                                                                                                                                                                                                                                           |
| ------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| M1 Library    | EPUB import, OPF metadata + cover extraction, library grid, delete with cascade                                                                                                                                                                                      |
| M2 Reader     | Paginated epub.js rendition, position persistence, TOC, themes, font size                                                                                                                                                                                            |
| M3 Highlights | Selection action bar, one highlight color set in Settings, painted annotations, tap a highlight to reopen its chat, per-book list, share a passage or thread with its book and a link back, share a Gutenberg book at a link that adds it to the recipient's library |
| M4 Chat       | Hosted relay, context assembly, streaming replies, persisted conversations                                                                                                                                                                                           |
| M5 Memory     | Rolling per-book digest injected into every new conversation, readable and editable under the reader's Memory tab                                                                                                                                                    |

Not yet done (M6): PWA share-target import, re-anchoring highlights by text when a CFI breaks, JSON import to match the existing export.

## Product development

Marginalia's product decisions are tracked publicly alongside the code. See [`PRODUCT_WORKFLOW.md`](PRODUCT_WORKFLOW.md) for the issue types, prioritization model, project-board conventions, definition of ready, and validation process. New work can start from structured GitHub issue forms for user problems, features, experiments, and bugs.

## Running it

```bash
npm run setup
npm run dev
```

For chat to work locally, put an OpenRouter key in `.env.local` (gitignored):

```
OPENROUTER_API_KEY=<a key from openrouter.ai/keys>
```

A Vite plugin serves `/api/chat` in dev using the same handler the deployed edge function runs, so `npm run dev` exercises the real relay — no Wrangler needed.

To use the deployed relay and its key instead, set `CHAT_RELAY_URL=https://rami.agenticpossible.com` in `.env.local`. Dev chat is then billed to the production key.

### Chat through Claude Code or Codex

The dev server can answer chat with a local agent CLI instead, using your own subscription and the MCP servers you allow ([decision 0009](docs/decisions/0009-local-agent-chat.md)). Install and sign in to the CLI, then set in `.env.local`:

```
CHAT_AGENT=claude          # or codex
CHAT_AGENT_MCP=tavily      # names from `claude mcp list` / `codex mcp list`, or *
```

To use your agent from the hosted app instead, run the bridge and pair it in Settings: see [docs/agent-bridge.md](docs/agent-bridge.md). Add `--save-dir <folder>` and the bridge also keeps a Markdown copy of every thread there.

Each reply runs the CLI once in an empty temporary directory with its built-in tools off (no shell, file or web access), so the agent can use only the MCP servers you list. A highlighted passage is untrusted text that the agent reads alongside those tools, so allow only servers you would let any book use: search and documentation, not mail or file access. Requests are accepted only from this machine. With Claude, your own hooks still run on each request. Replies start after a few seconds of CLI and MCP startup, and Codex sends each message whole rather than streaming it. Readers who have not paired a bridge, and the KOReader plugin, keep using OpenRouter.

```bash
npm run build     # production build + service worker
npm run lint      # oxlint
npm run typecheck # PWA, relay, and test-harness type checks
npm run test:list # collect Vitest tests without running them
npm run check     # lint + typecheck + PWA/KOReader unit and integration tests
```

See [AGENTS.md](AGENTS.md) for application boundaries, conventions, focused tests,
and interactive QA. CI runs the documented checks and production build.

For a containerized environment, follow the
[devcontainer setup and smoke check](.devcontainer/README.md). A dedicated CI job
builds it, runs post-create setup, and exercises the reader inside the container.

`npm run quality` and `npm run test:qa` add formatter, dead/duplicate code, and
desktop/mobile browser gates. Setup installs a pre-commit hook. See
[architecture](docs/architecture.md), [API contracts](docs/api.openapi.yml), and
[operations/privacy](docs/operations.md).

## Inference

Unless the reader has paired a local agent bridge (below and [docs/agent-bridge.md](docs/agent-bridge.md)), the browser POSTs to `/api/chat`, a Cloudflare Worker route that adds the OpenRouter key and forwards to OpenRouter. Visitors need no account, and the key never reaches the client.

| Model                       | Provider routing                                                   |
| --------------------------- | ------------------------------------------------------------------ |
| `google/gemma-4-26b-a4b-it` | Cloudflare first (fastest endpoint for this model), others allowed |

One route, so every request through the relay is billed; a paired reader's chats go to their own agent instead. A free-tier route (`:free`, served by Google AI Studio) used to run ahead of it, but it drew on a shared upstream pool that was regularly exhausted: most requests paid a refused round-trip before falling through to the paid model anyway, and the ones the free tier did answer came from the slower endpoint. Dropping it cut a wasted round-trip off the common path and made the faster provider the default for every answer, at the cost of a free-tier buffer that was mostly not there. **Watch the credit limit on the OpenRouter key** — it is now the only thing between the site and its own bill.

### Deploying

The app deploys to Cloudflare Workers at `rami.agenticpossible.com`. The old
`marginalia.adjacentpossible.dev` route stays as an alias: KOReader plugins
installed before the rename still send chat there.
The root `wrangler.jsonc` serves the Vite output as Worker static assets, routes
`/api/chat` through `workers/app/src/index.ts`, and applies the security
headers. Keep the OpenRouter key as a Worker secret rather than a Wrangler
variable:

```bash
npm run cloudflare:types
npx wrangler secret put OPENROUTER_API_KEY
npm run deploy:cloudflare
```

Cloudflare Workers Builds watches `main`, runs `npm run build:cloudflare`, and
deploys with `npx wrangler deploy`. The Worker name in Cloudflare must remain
`marginalia` so it matches the checked-in Wrangler configuration.

Because the relay is open to anyone who loads the site, `shared/relay.ts` pins the model and provider server-side and caps message count, payload size and output tokens. It also rejects cross-origin requests and throttles per IP, but both are best-effort — an Origin header can be forged, and edge isolates don't share the throttle state. **Set a credit limit on the OpenRouter key**; that is the only hard ceiling on spend.

### Untrusted book content

Book content is treated as untrusted. EPUB scripts are not allowed to run. The book frame is `sandbox="allow-same-origin allow-scripts"`, because WebKit (every iPad and iPhone browser) delivers no events from a frame without `allow-scripts`, so taps and selection would go dead. That pair voids the sandbox, so every section passes through `src/lib/bookScripts.ts` before it renders: a `script-src 'none'` policy goes first in its head, scripts are disarmed, and event-handler attributes and refreshes are stripped. Scripted or interactive EPUBs lose their interactivity; the text still renders. Text drawn from a book is also fenced with a per-request delimiter before it reaches the model, so a passage cannot pose as an instruction. A CSP set in `workers/app/src/index.ts` is the second layer: `connect-src` allows only this origin, which covers `/api/chat` since the relay is same-origin.

## How it works

```
Library ──> Reader (epub.js) ──> Selection bar ──> Chat sheet
   │            │                                      │
   └──────── IndexedDB (Dexie) ───────────────────────┘
     books · highlights · conversations · messages
     bookMemory · settings
                                                  │ fetch
                                                  ▼
                                   /api/chat (Cloudflare Worker)
                                                  │
                                                  ▼
                                       OpenRouter ──> Gemma 4 26B
```

Each conversation's system prompt carries the book metadata, the current chapter and percentage, the highlighted passage, roughly 2,400 characters of surrounding prose, the book's memory digest, and an optional spoiler guard.

After every few messages, a cheap background call folds the exchange into that book's digest (capped around 250 words), which is then injected into every future conversation for the book. Failures there are swallowed so the summarizer can never break the chat.

The digest is the only thing carried between conversations, so it is also the only thing a reader cannot reconstruct from the transcripts. The Memory tab on a book's chats screen shows it verbatim, lets the reader rewrite or clear it, and renders the whole system message it ends up inside. Later automatic updates merge into whatever is stored, so an edit carries forward rather than being summarized away.

## Notes on the tricky parts

These all came out of bugs found by driving the real UI, and they share one root
cause: epub.js lays a spine section out as a single strip far wider than the screen,
so anything measured against the viewport needs the scroll offset applied first.

**Tap coordinates.** epub.js re-emits iframe clicks with a `clientX` measured from the
start of that strip, not the visible page. Comparing it against the viewport width made
every tap past the first page read as "right edge", so the reader turned forward on
every tap and both tap-back and tap-to-toggle-chrome were unreachable. The click handler
in `src/lib/useReader.ts` subtracts `.epub-container`'s `scrollLeft` before deciding.
Two related rules live there too: a click that finishes a drag-selection is not a page
turn, and a tap on a highlight is claimed by the annotation callback, which needs the
turn deferred by a task because marks-pane hand-proxies the same DOM event and the
handler order is not guaranteed.

**Single-file books.** Project Gutenberg puts an entire book in one XHTML file and splits chapters with `#anchor` fragments. Matching the table of contents on document href alone marks _every_ chapter as current at once, so chapter detection resolves each anchor to a CFI and compares it against the reading position (`src/lib/chapters.ts`). Anchors are memoised per document — a 135-chapter book would otherwise re-measure the DOM on every page turn.

**Layout drift.** epub.js paginates such a file into a single strip tens of thousands of pixels wide. Images that finish loading after a jump reflow that strip and drag the target anchor several chapters off-screen, so navigation displays the target, waits for images and one animation frame, then displays it again (`goToSettled` in `src/lib/useReader.ts`).

Chapter titles are matched against the page's **end** CFI, not its start: when a chapter heading appears partway down a page, the reader can see the new chapter even though the page still opens with the tail of the previous one.

`useReader` takes a book _id_ rather than a book record, because `useLiveQuery` returns a fresh object after every write and the hook writes the reading position on every relocate — depending on the record rebuilt the rendition in a loop.

## Limitations

- DRM-protected EPUBs (Adobe, Kindle formats) are rejected on import. DRM-free only.
- Highlights are anchored by CFI. The passage text is stored alongside for future re-anchoring, but the text-search fallback is not implemented yet.
- Export produces a JSON backup of highlights and conversations; book files are not included, and there is no import yet.
- iOS Safari caps IndexedDB more aggressively than Android. This is Android-first.
