---
name: telegram
description: Read and search the user's personal Telegram account via a saved local MTProto session. NEVER use this skill or access Telegram automatically; you may ask the user for permission when Telegram data would help, and must wait for explicit user approval before running any Telegram command.
---

# Telegram

## Permission policy (mandatory)

- **Never use Telegram on your own initiative.** Do not run any Telegram script, connect to Telegram, or read the session file unless the user has explicitly authorized Telegram access for the current task.
- If Telegram messages, chats, or files would genuinely help with a task, **you may ask the user for permission**, briefly explaining what you want to check, and **wait for explicit approval** before touching Telegram.
- Explicit permission applies only to the task it was granted for; do not carry it over silently to unrelated future tasks.
- Keep all Telegram operations **read-only** by default. Never send, edit, delete, forward, or react to messages unless the user explicitly instructs you to.
- Never print, log, commit, or copy the contents of the session file.

## Local session and runtime

- Session file: `~/.local/share/telegram-agent/session.json` (mode `0600`, strictly local and never committed to dotfiles or any repository).
- Node runtime and GramJS dependency (`telegram`): `~/.local/share/telegram-agent/` (auto-installed on first run if absent).
- Helper CLI: `scripts/tg.mjs` in this skill directory (`~/.codex/skills/telegram/scripts/tg.mjs`).

## Usage (only after explicit user approval)

```bash
TG=~/.codex/skills/telegram/scripts/tg.mjs

node "$TG" whoami
node "$TG" dialogs --limit 150
node "$TG" history --peer me --since 2025-01-01 --limit 200
node "$TG" history --peer <chat_id_or_username> --since 2025-01-01 --until 2025-12-31 --limit 200
node "$TG" search --query "booking.com" --since 2024-01-01 --limit 100
node "$TG" search --peer <chat_id> --query "hotel" --limit 100
```

## Re-authorization (if the session expires or is missing)

Request credentials through the harness's secret prompt (`request_secret` with `delivery: "file"`, never plain chat), then run:

```bash
node "$TG" auth-send-code --phone-file <phone_file> [--api-id-file <id_file>] [--api-hash-file <hash_file>]
node "$TG" auth-sign-in --code-file <code_file> [--password-file <2fa_file>]
```
