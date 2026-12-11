```text
    ┌─────────────────────────┐
    │ ╲                     ╱ │     mailTerm
    │   ╲                 ╱   │     your Mac's Mail, in the terminal
    │     ╲_____________╱     │
    │                         │     ◆ inbox   ▲ unread   ✦ files   ❖ hide
    └─────────────────────────┘
```

# mailTerm

Your macOS Mail in the terminal. The command is `mt`. No account setup: it reads
what the Mail app has already downloaded.

## Install

    brew install SOFTowaha/tap/mailterm

That is all. Then:

    mt                    # your inbox
    mt ui                 # full-screen: click or press Enter to read
    mt files 12345        # open an attachment right from the terminal

If Homebrew says the tap is untrusted, run `brew trust SOFTowaha/tap` once, after
reading the formula (`brew cat SOFTowaha/tap/mailterm`). For the newest unreleased
changes, use `brew install --HEAD SOFTowaha/tap/mailterm`. Or build it yourself:
`swift build -c release`, then copy `.build/release/mt` onto your `PATH`.

`mt` needs Full Disk Access for your terminal app (System Settings > Privacy &
Security) and nothing else: see Requirements below.

![Full-screen mode: your inbox with a coloured badge for the address each message was sent to](docs/cover.webp)

## Screenshots

All messages shown are invented. They are drawn from a made-up mailbox
(`Scripts/demo_mail.py`), not from a real one.

### The list (`mt`)

Unread messages are bold with a dot. Each has a badge for the address it was
sent to, and sensitive subjects (a payslip, a sign-in code, a bank statement)
are masked.

![The inbox as a list with coloured badges and masked subjects](docs/list.webp)

### Reading (`mt 20427`)

Replies are quoted in colour, long links shrink to their site (click to open in
iTerm2) and the badge shows which of your addresses it came to.

![A message with a coloured header, bullets, a shortened link and a quoted reply](docs/read.webp)

### Search (`mt invioce pdf from dana`)

Words in any order, typos corrected, and plain-English filters. `mt` prints how
it read the search.

![A search with a misspelt word that still finds the invoice](docs/search.webp)

### Full-screen reader (`mt ui`)

![The reader inside full-screen mode with its key hints](docs/ui-read.webp)

    mt                  # inbox messages from the last 3 days (● = unread)
    mt --days 14        # go back further; mt --all for no limit
    mt delete 123 456   # move messages to Trash (or: mt rm)
    mt unread
    mt pat papers       # any other words search; "mt search ..." also works
    mt search invoice
    mt search unread pdf from alex last month
    mt search to mun since september thesis
    mt 12345            # one message as plain text (or: mt read 12345)
    mt ui               # pick with arrows or clicks, no typing of IDs
    mt accounts         # what each badge stands for
    mt open 12345       # show it in the Mail app
    mt files 12345      # list its attachments; "mt files 12345 2" shows #2 here
    mt files 12345 --folder   # all attachments in Finder (--open, --save DIR)
    mt hide instagram   # stop showing a sender in the inbox; mt unhide instagram undoes it
    mt --from dana      # only mail from dana (also --to BADGE); "mt 30 days ago" works too
    mt reply 12345      # --all to include everyone
    mt send ann@example.com --from mun
    mt -n 50 --json

In iTerm2 and WezTerm each message starts with the site icon of the address it
was sent to (see Icons below); elsewhere it starts with a small coloured symbol
(◆ ▲ ✦ …) for that address.
`mt emoji` creates `~/.config/mailTerm/emoji`, listing your accounts with their
default symbols. Remove the `#` and change one (any symbol or emoji), e.g. `me@example.com 🏫` (a badge name
works instead of an address). `mt accounts` shows the result. To rename a badge
(shown when reading), add a line such as `me@example.com work` to
`~/.config/mailTerm/badges`.
Set `NO_COLOR` to turn colour off.

- Reading a message (`mt ID`, or Enter in `mt ui`) marks it read in Mail. Add `--keep-unread` to skip that.
- `send` and `reply` open your editor, then Mail does the sending. Nothing goes
  out until you type `send`; `d` opens it as a draft in Mail instead. Mail must
  be allowed to be controlled by your terminal. No attachments yet.
- Needs Full Disk Access for your terminal app.
- Reads `~/Library/Mail/V10`, an undocumented format that a macOS update may change.
- New mail appears only while Mail is fetching it.

Full reference: `man mt` (the page is `man/mt.1`).

## Interactive mode

`mt ui` (or `mt ui invoice` to start from a search) shows the list full-screen.
Click a message or press Enter to read it (this marks it read); `?` lists the
keys. While reading, `f` shows the message's files in Finder and `1`-`9` opens
one. In iTerm2, hold Option while dragging to select text, because the mouse is
in use.

## Attachments

    mt files 12345                list them, numbered, with sizes
    mt files 12345 2              show #2 here
    mt files 12345 2 --open       open #2 in its usual app (Preview, Numbers, ...)
    mt files 12345 --folder       put them all in a Finder window
    mt files 12345 --save ~/Desktop

Showing a file here works for images (inline in iTerm2 and WezTerm), PDFs, Word
and text files, CSV, JSON and similar; anything else opens in its app. Programs
and scripts (`.app`, `.sh`, `.command`, ...) are saved but never opened. Files
Mail has not downloaded yet are skipped: open that message once in Mail.

## Theme

`mt theme` creates `~/.config/mailTerm/theme`, listing every colour with its
default. Remove the `#` from a line and change it. Colours are 0-255 or
`#rrggbb`.

## Icons

The first time you list mail, `mt` downloads each account's site icon (from
its own domain, e.g. mun.ca) into `~/.config/mailTerm/icons` and does not ask
again; a failed download is retried after a day. To use your own, put a small
image there named after the address, the badge name or the domain
(`me@example.com.png`, `work.png`). Delete a file to fetch it again. Accounts
without an icon show a letter icon, or their symbol outside those terminals.

## Hiding senders

    mt hide instagram       # stop listing senders matching "instagram"
    mt hide                 # what is hidden now
    mt unhide instagram     # bring them back

This edits `~/.config/mailTerm/mute`, one word per line, which you can also edit
by hand (`#` starts a comment). Inbox lists leave out any sender whose name or
address contains a word. Searches still find them, and `--all` shows everything.
(This is separate from the `hide` file under Hidden subjects below.)

## Hidden subjects

Lists mask subjects that look sensitive (passwords, sign-in codes, banking,
tax, health) as `•••• ••••`. Opening a message shows it, and `--show` unmasks a
list. Add your own words or senders to `~/.config/mailTerm/hide`, one per line.
It matches keywords, so it will miss some: check before sharing your screen.

## Search

`mt --from dana` and `mt --to mun` narrow any list or search to a sender or one
of your badges. Dates understand `today`, `last week`, `in november`,
`since 2025` and `30 days ago` (that day; `2 weeks ago` is the week that began
then).

Words can come in any order and match subject, sender and Mail's short preview,
not the full body. A word that matches nothing is corrected to the closest one.
Filters are matched by fixed rules (no AI), and `mt` prints how it read them.

## Requirements

macOS 14 or later, the Mail app with your accounts added, and Full Disk Access
for your terminal app (System Settings > Privacy & Security). Sending and
replying also need your terminal allowed to control Mail. Its only network
requests are the one-time icon downloads, to your own accounts' sites.

## Development

    swift build -c release    # builds .build/release/mt
    swift test

`MT_MAIL_DIR` and `MT_CONFIG_DIR` point mt at another Mail folder and config
folder. To redraw the screenshots from the invented mailbox (needs `pyte`,
Google Chrome and `cwebp`):

    python3 Scripts/screenshots.py .build/release/mt docs
