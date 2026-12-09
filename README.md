# mailTerm

Your macOS Mail in the terminal. The command is `mt`. No account setup: it reads
what the Mail app has already downloaded.

    brew install SOFTowaha/tap/mailterm
    mt                    # your inbox
    mt ui                 # full-screen: click or press Enter to read

    mt                  # newest inbox messages (● = unread)
    mt unread
    mt pat papers       # any other words search; "mt search ..." also works
    mt search invoice
    mt search unread pdf from alex last month
    mt search to mun since september thesis
    mt 12345            # one message as plain text (or: mt read 12345)
    mt ui               # pick with arrows or clicks, no typing of IDs
    mt accounts         # what each badge stands for
    mt open 12345       # show it in the Mail app
    mt reply 12345      # --all to include everyone
    mt send ann@example.com --from mun
    mt -n 50 --json
