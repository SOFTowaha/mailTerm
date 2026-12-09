"""Builds an invented Mail folder for screenshots and tests.

Every person, address and message here is made up. Point mt at the result:

    python3 Scripts/demo_mail.py /tmp/demo-mail
    MT_MAIL_DIR=/tmp/demo-mail MT_CONFIG_DIR=/tmp/demo-config mt
"""
import base64, sqlite3, sys, time, uuid
from pathlib import Path

ME = {  # account id -> (address, name)
    "A1B2C3D4-0001-4000-8000-000000000001": ("alex@northwind.example", "Alex Rivera"),
    "A1B2C3D4-0002-4000-8000-000000000002": ("alex.rivera@fastmail.example", "Alex Rivera"),
    "A1B2C3D4-0003-4000-8000-000000000003": ("hello@riverastudio.example", "Alex Rivera"),
}
WORK, HOME, STUDIO = list(ME)

QUOTED = """Hi Alex,

Thanks for sending the draft. A few notes before Friday:

- Move the pricing section up, it is what people ask about first
- Add the three customer quotes from the October interviews
- Cut the appendix to one page

The numbers are in the shared sheet: https://docs.northwind.example/d/1xYz-roadmap-q4/edit?usp=sharing&ouid=1083746529104&rtpof=true

On Mon, Dec 7, 2026, Alex Rivera wrote:
> Here is the first pass of the Q4 roadmap review.
> I kept it to five slides and left the budget for last.
>
> Happy to change the order if it helps.

Priya
"""

NEWSLETTER = """<html><body><h1>The Weekly Terminal</h1>
<p>Issue 212: small tools for big screens.</p>
<ul><li><a href="https://news.terminal.example/r/8f3a91c2d4e5b6a7c8d9e0f1a2b3c4d5e6f7a8b9?utm_source=weekly&utm_medium=email&utm_campaign=issue212">A tiny mail client for macOS</a></li>
<li><a href="https://news.terminal.example/r/1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b?utm_source=weekly&utm_medium=email&utm_campaign=issue212">Ten shell tricks you forgot</a></li></ul>
<p>Read it online: <a href="https://terminal.example/issues/212">terminal.example/issues/212</a></p>
<p>You are receiving this because you subscribed. <a href="https://news.terminal.example/unsubscribe/abcdef0123456789abcdef0123456789?list=weekly">Unsubscribe</a></p>
</body></html>"""

# (minutes ago, account, from name, from address, subject, read, flagged, body, attachment)
INBOX = [
    (25,    WORK,   "Priya Natarajan", "priya@northwind.example", "Re: Q4 roadmap review", False, False, QUOTED, None),
    (70,    HOME,   "GitHub", "notifications@github.example", "[mailterm] Pull request #12: reply threading", False, False, "Marco opened a pull request.\n\nhttps://github.example/alex/mailterm/pull/12\n", None),
    (190,   HOME,   "Marco Bellini", "marco@fastmail.example", "Lunch on Thursday?", True, False, "Are you around Thursday? The new ramen place opens at noon.\n\nMarco\n", None),
    (300,   WORK,   "Northwind Payroll", "payroll@northwind.example", "Your November payslip is ready", False, False, "Your payslip is ready to view in the portal.\n", None),
    (370,   HOME,   "Fastmail", "security@fastmail.example", "Your verification code", False, False, "Your verification code is 482913. It expires in ten minutes.\n", None),
    (1500,  WORK,   "Dana Okafor", "dana@brightlane.example", "Invoice 2026-114 attached", True, False, "Hi Alex,\n\nInvoice for the November workshop is attached. Net 30.\n\nDana\n", "invoice-2026-114.pdf"),
    (1700,  HOME,   "The Weekly Terminal", "hello@terminal.example", "Issue 212: small tools for big screens", False, False, NEWSLETTER, None),
    (2900,  STUDIO, "Jun Park", "jun@parkcreative.example", "Re: Logo files for the studio site", True, False, "Attached are the SVGs and the font licence.\n\nJun\n", "logo-files.zip"),
    (3000,  WORK,   "Calendar", "calendar@northwind.example", "Invitation: Design sync, Fri Dec 11, 14:00", True, False, "You have been invited to Design sync.\n", None),
    (4300,  HOME,   "Sam Whitfield", "sam@fastmail.example", "Photos from the weekend", True, False, "Here are the ones from the lake. The sunset one is my favourite.\n\nSam\n", None),
    (5700,  HOME,   "Riverside Bank", "alerts@riverside.example", "Your November statement is ready", True, False, "Your statement is now available online.\n", None),
    (7300,  WORK,   "Priya Natarajan", "priya@northwind.example", "Re: Hiring plan", True, False, "Let's keep the two open roles and revisit in January.\n\nPriya\n", None),
    (8700,  STUDIO, "Tomas Eriksen", "tomas@harbourcafe.example", "Quote request: brand refresh", False, False, "We would like a quote for a new logo and menu design for the cafe.\n\nTomas\n", None),
    (11500, WORK,   "Lena Fischer", "lena@meridian.example", "Conference talk abstract: feedback", True, True, "Your abstract is strong. I would tighten the second paragraph.\n\nLena\n", None),
    (14400, HOME,   "Skyline Air", "tickets@skyline.example", "Your boarding pass to Halifax", True, False, "Your boarding pass is attached.\n", "boarding-pass.pdf"),
    (20000, WORK,   "Dana Okafor", "dana@brightlane.example", "Workshop slides", True, False, "Thanks again for the session. Slides are linked below.\n\nDana\n", "workshop-slides.pdf"),
    (33000, STUDIO, "Mia Chen", "mia@papertrail.example", "Re: Packaging mockups", True, False, "These look great. Can we try the darker green?\n\nMia\n", None),
]
SENT = [  # a few messages from each address, so mt can tell which addresses are yours
    (WORK, "priya@northwind.example", "Q4 roadmap review"),
    (WORK, "dana@brightlane.example", "Re: Invoice question"),
    (WORK, "lena@meridian.example", "Talk abstract"),
    (WORK, "priya@northwind.example", "Hiring plan"),
    (HOME, "marco@fastmail.example", "Re: Lunch on Thursday?"),
    (HOME, "sam@fastmail.example", "Weekend plans"),
    (HOME, "marco@fastmail.example", "Book recommendation"),
    (STUDIO, "jun@parkcreative.example", "Logo files for the studio site"),
    (STUDIO, "mia@papertrail.example", "Packaging mockups"),
    (STUDIO, "tomas@harbourcafe.example", "Re: Quote request"),
]

SCHEMA = """
CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, url TEXT);
CREATE TABLE subjects (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, subject TEXT);
CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, address TEXT, comment TEXT);
CREATE TABLE summaries (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, summary TEXT);
CREATE TABLE messages (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, global_message_id INTEGER, subject_prefix TEXT,
  subject INTEGER, summary INTEGER, sender INTEGER, date_received INTEGER, mailbox INTEGER,
  read INTEGER, flagged INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0);
CREATE TABLE labels (message_id INTEGER, mailbox_id INTEGER);
CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER, address INTEGER, type INTEGER, position INTEGER);
CREATE TABLE attachments (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, message INTEGER, attachment_id TEXT, name TEXT);
"""


def emlx(sender, name, to, subject, when, body, attachment):
    date = time.strftime("%a, %d %b %Y %H:%M:%S +0000", time.gmtime(when))
    head = f"From: {name} <{sender}>\nTo: {to}\nSubject: {subject}\nDate: {date}\nMessage-ID: <{uuid.uuid4()}@demo.example>\nMIME-Version: 1.0\n"
    if body.startswith("<html"):
        message = head + 'Content-Type: text/html; charset="utf-8"\n\n' + body
    elif attachment:
        data = base64.b64encode(b"demo attachment").decode()
        message = (head + 'Content-Type: multipart/mixed; boundary="b1"\n\n--b1\nContent-Type: text/plain; charset="utf-8"\n\n'
                   + body + f'\n--b1\nContent-Type: application/octet-stream; name="{attachment}"\n'
                   f'Content-Disposition: attachment; filename="{attachment}"\nContent-Transfer-Encoding: base64\n\n{data}\n--b1--\n')
    else:
        message = head + 'Content-Type: text/plain; charset="utf-8"\n\n' + body
    raw = message.encode()
    return str(len(raw)).encode() + b"\n" + raw + b"\n<?xml version=\"1.0\"?><plist/>"


def build(root, now=None):
    root, now = Path(root), now or int(time.time())
    (root / "MailData").mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(root / "MailData" / "Envelope Index")
    db.executescript(SCHEMA)
    ids = {}

    def one(table, column, value, extra=None):
        key = (table, value, extra)
        if key not in ids:
            if extra is None:
                cur = db.execute(f"INSERT INTO {table} ({column}) VALUES (?)", (value,))
            else:
                cur = db.execute(f"INSERT INTO {table} (address, comment) VALUES (?, ?)", (value, extra))
            ids[key] = cur.lastrowid
        return ids[key]

    boxes = {}
    for account in ME:
        for box in ("INBOX", "Sent Messages"):
            boxes[account, box] = one("mailboxes", "url", f"imap://{account}/{box.replace(' ', '%20')}")
    next_id = 20400

    def add(account, box, sender, name, to_address, subject, when, read, flagged, body, attachment):
        nonlocal next_id
        next_id += 1
        prefix = ""
        for p in ("Re: ", "Fwd: "):
            if subject.startswith(p):
                prefix, subject = p, subject[len(p):]
        summary = body.strip().split("\n")[0][:120] if not body.startswith("<html") else "Issue 212: small tools for big screens"
        db.execute("INSERT INTO messages (ROWID, global_message_id, subject_prefix, subject, summary, sender, date_received, mailbox, read, flagged)"
                   " VALUES (?,?,?,?,?,?,?,?,?,?)",
                   (next_id, next_id, prefix, one("subjects", "subject", subject), one("summaries", "summary", summary),
                    one("addresses", "address", sender, name), when, boxes[account, box], int(read), int(flagged)))
        db.execute("INSERT INTO recipients (message, address, type, position) VALUES (?,?,?,?)",
                   (next_id, one("addresses", "address", to_address, ""), 0, 0))
        if attachment:
            db.execute("INSERT INTO attachments (message, attachment_id, name) VALUES (?,?,?)", (next_id, "1", attachment))
        folder = root / account / f"{box}.mbox" / "DEMO-STORE" / "Data"
        for digit in reversed(str(next_id // 1000)):
            folder = folder / digit
        folder = folder / "Messages"
        folder.mkdir(parents=True, exist_ok=True)
        (folder / f"{next_id}.emlx").write_bytes(emlx(sender, name, to_address, ("Re: " if prefix else "") + subject, when, body, attachment))

    for account, address, subject in SENT:
        mine, who = ME[account]
        add(account, "Sent Messages", mine, who, address, subject, now - 86400 * 20, True, False, "Sent earlier.\n", None)
    for minutes, account, name, sender, subject, read, flagged, body, attachment in reversed(INBOX):
        add(account, "INBOX", sender, name, ME[account][0], subject, now - minutes * 60, read, flagged, body, attachment)
    db.commit()
    db.close()


if __name__ == "__main__":
    build(sys.argv[1])
    print("demo mail written to", sys.argv[1])
