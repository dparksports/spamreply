<p align="center">
  <img src="Assets/icon_1024.png" width="128" alt="SpamReply app icon">
</p>

<h1 align="center">SpamReply</h1>

<p align="center">
  <strong>Paste any spam email — send the right opt-out, automatically.</strong><br>
  A native macOS app that helps California residents fight email spam and exercise
  their CCPA/CPRA rights. 100% on-device; sends through your own mail accounts.
</p>

<p align="center">
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/license-Apache--2.0-blue"></a>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-black">
  <img alt="Swift" src="https://img.shields.io/badge/Swift%20tools-5.9-F05138">
</p>

<p align="center">
  <img src="Assets/infographic.png" width="820" alt="SpamReply pipeline: paste → classify → opt out → track">
</p>

## Get it

Download `SpamReply-…-macos.zip` from the
[latest release](https://github.com/dparksports/spamreply/releases/latest), unzip it, and drag
**SpamReply.app** into Applications. Requires macOS 13+. The app is ad-hoc signed, so the first
launch needs the usual right-click → **Open** confirmation.

## The pipeline

```
paste → parse → classify → plan → [send | unsubscribe | report] → history + response clocks
```

| Classifier verdict | Action |
| --- | --- |
| **Legitimate marketer** (List-Unsubscribe header present, low spoof score) | **RFC 8058 one-click unsubscribe** — POSTs `List-Unsubscribe=One-Click` directly to the sender's endpoint. Instant, sanctioned, no reply → no address-confirmation risk. A formal CCPA letter is offered as the paper trail. |
| Same, but no one-click endpoint | **CCPA opt-out letter** (Cal. Civ. Code §§ 1798.120/1798.135, 15-business-day rule per 11 C.C.R. § 7026), deletions variant (§ 1798.105 + 45-day window per § 1798.130(a)(2)) as the alternative |
| **Cold spam** (no list headers) | **Removal demand** citing CAN-SPAM (16 C.F.R. § 316.4, 10 business days) with CCPA opt-out language as backup |
| **Suspected phishing** (spoof/phish scores high) | **Never replies.** Drafts a report to `reportphishing@apwg.org` / `spam@uce.gov` with headers + text + HTML body. Replying confirms your address is live. |

**Auto-extracted identity** — your address is detected from the pasted message itself
(`Delivered-To` → `Received: … for <…>` → `To:`/`Cc:` → "sent to …" body phrasing →
emails embedded in tracked links), normalized (`U.sEr+news@Gmail.com` ≡ `user@gmail.com`),
filtered against the sender and role mailboxes, then persisted and shown in the
assessment card.

### Safety gates (the supervised Outbox)

- **10-minute undo window** — queued items sit in the Outbox and can be cancelled
- **Pre-send verification** — spoofing score thresholds decide whether a reply is even offered
- **Daily rate limits** — 25 emails/day, 100 one-click POSTs/day (protects your account
  from provider throttling); failed sends don't count
- **7-day cooldown per sender** — no re-arguing with spammers
- **Audit history** with the CCPA response clocks: badges turn at the 45-day window and
  90-day extended window, with local notifications at those marks

### Case files & escalation (when they don't stop)

Every letter sent is archived verbatim in a per-sender-domain **case file**. When spam
from the same domain arrives again, the app matches the case, counts the sighting, and
**auto-escalates the next draft** — SECOND NOTICE, then THIRD, then FINAL — each citing
the prior letters by date and warning that every post-deadline email is a separate
violation (16 C.F.R. § 316.4; 11 C.C.R. § 7026; § 1798.135). The Cases pane provides:

- **Timeline** of all letters plus post-notice spam sightings, with your own notes
- **Regulator complaint packs** — ready-to-paste text for the California AG
  (oag.ca.gov) and the FTC (reportfraud.ftc.gov), with chronology and statute citations
- **Markdown export** — full case file (chronology + verbatim letters) for lawyers or records

## Build & run

Requires macOS 13+ and the Swift toolchain (Command Line Tools are enough — no Xcode
needed, the UI is pure AppKit):

```bash
swift build -c release
./make-app.sh          # → build/SpamReply.app (ad-hoc signed, icon included)
open build/SpamReply.app
```

Run the test suite (self-contained harness, exit code reflects pass/fail):

```bash
swift run SpamReplyTests
```

Or run the binary directly: `swift run SpamReply`.

Layout has its own check, because "the process stayed alive" says nothing about
whether the window rendered correctly. It shows every pane in an off-screen
window with deliberately long sample data and fails if anything overlaps, clips,
or spills out of its card — and it renders each pane so you can look:

```bash
.build/release/SpamReply --layout-test --render-dir=build/layout-check   # ci.sh runs this too
```

Brand assets are generated with CoreGraphics, no image tools required:

```bash
swift run IconGen      # → Assets/icon_1024.png, Assets/AppIcon.icns, Assets/infographic.png
```

### Local CI & releases

One script runs the whole pipeline — tests, release build, layout check, app
bundle, and a distributable zip under `build/dist/`:

```bash
./ci.sh            # version derived from the latest git tag
./ci.sh 1.2.3      # explicit version override
```

**Versioning is CalVer (date-based):** tags look like `v2026.12.19`; for
multiple releases on the same day, append `.N` (`v2026.12.19.2`).

Releases are cut locally with that artifact:

```bash
git tag v$(date +%Y.%m.%d) && git push origin v$(date +%Y.%m.%d)
./ci.sh
gh release create v$(date +%Y.%m.%d) build/dist/*.zip --title "SpamReply $(date +%Y.%m.%d)" --notes "…"
```

### First-run prompts

1. **Automation** — the first queued letter asks macOS to let SpamReply control Mail.
2. **Notifications** — asked once, for the 45/90-day follow-up reminders.

## Using it

1. Paste a spam email (⌘⇧V, the Paste button, or drag an `.eml` file onto the paste
   box). Full headers give the best analysis (Apple Mail: *View → Message → All Headers*
   or *Message → Forward as Attachment* — both are handled), but rendered text alone
   still works in a best-effort mode.
2. Read the assessment: category badge, spoof/phish scores, and the exact signals that fired.
3. Review the editable To/Subject/Body. Three one-click sample emails are built in if you
   just want to see it work.
4. Choose the exit: **Copy All** (works with any mail client, including Gmail web),
   **Open in Mail**, **Gmail Compose**, **Unsubscribe Now**, or **Add to Outbox**.
5. Set your identity in **Profile…** — usually auto-filled from the pasted message;
   it lives in `~/Library/Application Support/SpamReply/`.

## Architecture

```
Sources/
  SpamReplyCore/            — the defensible core (no UI, fully tested)
    HeaderParser.swift        RFC 5322 unfolding, addressing, RFC 2047, QP/base64
    BodyDecoder.swift         multipart recursion, charsets, message/rfc822
    LinkExtractor.swift       HTML anchors + plain-text URLs
    UnsubscribeFinder.swift   List-Unsubscribe parsing, RFC 8058 detection, body fallback
    EmailParser.swift         entry point (full-header + loose modes)
    ProfileAutoFill.swift     recipient detection → consumer identifier
    Classifier.swift          spoof/phish scoring → category
    TemplateEngine.swift      statute-cited letters
    ActionPlanner.swift       category → action pipeline
    Senders.swift             RFC 8058 POSTer + Mail.app osascript bridge
    Store.swift               JSON persistence + rate limiter
    CaseStore.swift           evidence ledger: per-domain case files
    NetworkSafety.swift       one-click endpoint validation (SSRF guards)
    QueueProcessor.swift      supervised queue (enqueue + process due items)
  SpamReply/                — AppKit app shell (window, panes, menus, reminders)
    LayoutTest.swift         off-screen layout check (SpamReply --layout-test)
  SpamReplyTests/           — self-contained harness (swift run SpamReplyTests)
  IconGen/                  — CoreGraphics generator for icons + infographic
Assets/                     — generated brand assets (icon set, .icns, infographic)
```

Security notes: message content reaches the Mail bridge through **environment variables**,
never interpolated into the AppleScript source, so attacker-controlled subjects can't
inject script. The app has **no mailbox access** — no credentials, no read/search/delete
capability, only compose + send via the macOS Automation grant. The malware posture:

- **Attachments are never extracted or opened** — attachment MIME parts are skipped outright
- **HTML is never rendered** (no WebKit); it's only string-scraped for links
- The one outbound network action (RFC 8058 POST) is hardened: **HTTPS-only, public hosts
  only** (no IP literals, localhost, or private ranges), no embedded credentials,
  re-validated on every redirect (max 5), **cookie-free ephemeral session**
- Pasted input is capped at 2 MB; phishing-report bodies at 64 KB
- Spam content is never written to disk — history stores only sender/subject metadata

## Honest limitations

- Plenty of spammers are **not** CCPA-covered businesses (thresholds exclude small fry),
  and covered businesses may only honor requests through designated channels — the
  letters say so explicitly and ask for the channel. The one-click path is the legally
  sanctioned machine opt-out; the letters are the paper trail and deterrence.
- Classifier thresholds are heuristics, tuned by the built-in samples — not a security
  boundary. Everything stays editable before sending.
- The Mail bridge sends from your default Mail account.
- Ad-hoc signing means macOS may re-ask the Automation permission after rebuilds. For
  daily use, sign with a Developer ID and notarize.

## License

[Apache License 2.0](LICENSE) — © 2026 Dan Park. Brand assets in `Assets/` are part of
the project and carry the same license.

---

Copyright © 2026 Dan Park.
Released under the [Apache License 2.0](LICENSE).
Made with ❤️ in California.
