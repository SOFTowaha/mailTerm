# mailTerm

Your macOS Mail in the terminal. The command is `mt`. No account setup: it reads
what the Mail app has already downloaded.

    brew install SOFTowaha/tap/mailterm
    mt                    # your inbox
    mt ui                 # full-screen: click or press Enter to read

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
was sent to (see Icons below); elsewhere it starts with a small coloured symbol (◆ ▲ ✦ …) for the address it was sent to.
`mt emoji` creates `~/.config/mailTerm/emoji`, listing your accounts with their
defaults. Remove the `#` and change one, e.g. `me@example.com 🏫` (a badge name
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
Click a message or press Enter to read it; `?` lists the keys. In iTerm2, hold
Option while dragging to select text, because the mouse is in use.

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

## Muting senders

Put words in `~/.config/mailTerm/mute`, one per line (`walmart`, `tesla`,
`newsletter`). Inbox lists leave out any sender whose name or address contains
one. Searches still find them, and `--all` shows everything. `#` starts a comment.

## Hidden subjects

Lists mask subjects that look sensitive (passwords, sign-in codes, banking,
tax, health) as `•••• ••••`. Opening a message shows it, and `--show` unmasks a
list. Add your own words or senders to `~/.config/mailTerm/hide`, one per line.
It matches keywords, so it will miss some: check before sharing your screen.

## Search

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
