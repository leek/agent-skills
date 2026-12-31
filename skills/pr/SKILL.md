---
name: pr
description: The pull request body format, built for fast human review. Use when writing or rewriting a PR body.
---

# PR

Use this template for the PR body. Skip preambles, keep prose brief, and use the project's domain language from `GLOSSARY.md` when it exists.

```markdown
## Summary

<one visual: pseudocode, call tree, file tree, diagram, or diff-sketch>

## Evidence

- **Before:** <screenshot / output / failing test run>
  **After:** <screenshot / output / passing test run>

## Merge Danger

**Door:** <one-way or two-way>

<optional: why>

**Blast radius:** <one word>

<optional: what could break on merge>
```

Lines the caller needs (`fixes #NNN`, one line per closed ticket) go after Merge Danger, unchanged. When the work resolves a GitHub issue of this repository (the brief, spec or ticket names it, as in `GitHub #NNN`), write `Fixes #NNN` there even if the caller did not: a bare number anywhere else in the body does not close the issue on merge. Never for an id from another tracker, which would close an unrelated GitHub issue with the same number.

## Summary

Pick the smallest view that makes the key point clear. Usually one; never all of them.

- Logic or an algorithm as pseudocode:

```text
on(invoice paid)
  if already reconciled
    return
  mark reconciled
  dispatch ReceiptMailer
```

- Runtime control flow as a call tree:

```text
CheckoutController@store
  PlaceOrder::handle
    ReserveStock
    ChargeCard
  OrderPlaced event
    SendConfirmation (queued)
```

- File responsibility or a broad refactor as a shallow file tree:

```text
app/
├── Actions/Billing/     # one class per billing operation
├── Models/Invoice.php   # owns invoice state
└── Jobs/SyncStripe.php  # pushes changes to Stripe
```

- Interaction or data flow as Mermaid:

```mermaid
sequenceDiagram
    participant User
    participant App
    participant Stripe
    User->>App: submit checkout
    App->>Stripe: create PaymentIntent
    Stripe-->>App: webhook payment_intent.succeeded
```

- A `diff` sketch when the point is what changes inside a shape that already exists. Match the shape to the topic (call tree, file tree, state flow):

```diff
 PlaceOrder::handle
   ReserveStock
+  ApplyCoupon
   ChargeCard
-  SendConfirmation
+  OrderPlaced event
+    SendConfirmation (queued)
```

- The whole block of code only when most of it is new, or when leaving context out would hide ownership or order.

Place each visual next to the short text it supports. Keep only the calls, files, states, and boundaries the reviewer needs.

## Evidence

Concrete proof that the change works, as a before and after.

- **Screenshots** are best, when the change is visual and the environment can take them.
- **Execution output** is next: the exact test that failed and now passes (name it, and sketch its steps as pseudocode), or command output before and after.

When the change is one a user or operator can exercise and this session ran no end-to-end check of it, run the `verify` skill before writing this section; its screenshots and output are the evidence. Two cases skip this: a stacked ticket PR, whose Evidence `implement`'s Stacked PRs sets (whole-branch verification follows in the closing PR), and a rewrite of an existing PR body that keeps its Evidence.

No evidence is a finding, not a blank: say what was not verified and why.

### Screenshots

When you open a PR, put every screenshot taken this session of what the PR builds into Evidence: from `verify`, from a `browser-test` run directory, or saved ad hoc. Leave out screenshots of other work and of failures you later fixed. Inspect each screenshot before uploading: never upload one that shows real customer or staff PII (names, emails, phone numbers) or secrets from a local database dump; re-shoot against fake/seeded records or redact first. When the PR changes what a page shows and no screenshot exists, `verify` is unfinished (outside the two cases above): take one of each changed surface now, or say in Evidence why the environment cannot. When nothing visual changed, skip this section; Evidence uses execution output. GitHub cannot attach a local file to a PR body, so upload them first. From inside the repo, run this skill's script (`<this-skill-dir>` is this skill's directory):

```bash
bash <this-skill-dir>/scripts/pr-assets.sh upload <pr-branch> <image>... > <scratch>/links.md
```

It commits the images to the orphan `pr-assets` branch (the PR diff stays clean; in a repo whose origin already holds namespaced `pr-assets/*` branches, the script uses `pr-assets/uploads` by itself, so upload without asking), pushes it, and prints one `![name](url)` line per image, linked through the branch path so it stays live until `repository-cleanup` prunes that PR's folder (the same script's `plan` and `prune`). Paste the lines under **After:**, or **Before:** for a screenshot of the old behaviour, each with a one-line caption of what it shows. If the push fails, keep the body, list the local paths under Evidence, and say the upload failed.

**Check published screenshots.** Keep the upload output in a separate scratch file per PR. After creating or editing the body, run:

```bash
bash <this-skill-dir>/scripts/pr-assets.sh check <pr-number> <scratch>/links.md
```

Match the returned count to the inspected files. On missing images, repair Evidence with the saved lines and check again. For a stack, check each ticket after its final edit and the integration PR against the combined lines. If capture, safe publication or upload was impossible, verify the published Evidence explains the gap. Report any unresolved failure before claiming delivery.

## Merge Danger

**Door.** A two-way door is cheap to walk back: revert and redeploy. A one-way door is not: a destructive migration, a data backfill, a public API or contract change, an email sent, a queue payload shape that in-flight jobs still carry.

**Blast radius.** What the change could touch if it is wrong. Consider every consumer: other modules, queued jobs, API clients, layout, mobile, scheduled commands.
