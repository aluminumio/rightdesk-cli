# rd tickets

ZenDrive support tickets. A ticket is addressed by its **number**, the `#2407` that the web and the
customer's emails show. Run `rd tickets <verb> --help` for all flags.

## `rd tickets list [-j]`

List tickets, newest first.

| Flag | Purpose |
|---|---|
| `--state S` | new / open / pending / closed (the web tabs; snoozed tickets are not shown) |
| `--spam` / `--no-spam` | only spam / leave out spam |
| `--search Q` / `-s Q` | subject, number, or email address |
| `--page N` / `--limit N` | pagination (max 100/page) |

## `rd tickets get NUMBER [-j]`

Show one ticket: state, spam, assignee, tags, and the thread (messages and notes, oldest first, as plain text).

## `rd tickets reply NUMBER [--body TEXT] --yes [-j]`

Email a reply to the customer. Without `--body`, the text comes from standard input. Emailing a customer
is an outward action, so `--yes` is required.

With `--note`, the text becomes an internal note and no email goes out; `--yes` is then not required.

```sh
rd tickets reply 2407 --note --body "Progress reset on request."
rd tickets reply 2407 --yes < reply.txt
```

## `rd tickets close NUMBER [-j]`

Close a ticket. The ticket gets the same "closed by" note as a close in the web.

## `rd tickets spam NUMBER [-j]`

Mark a ticket as spam (the `spam` tag and flag). This does not close it.
