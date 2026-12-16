# Setting up the super bot, and its rarer cases

Read with `super-bot.md`, which has the bot's rules. This file is for the setup, the avatar, moving a terminal super to a bot, and a task's own chat.

## Setting it up

The user creates the bot in Orca (it cannot be created from a terminal: `orca bot create --offer` runs only from a bot's chat) and names it, for example `super-orchestrator`. Then:

1. With the owner's approval, write its `SOUL.md` from `templates/super-bot-SOUL.md`, with the workspace path, the two languages and the user's permission for `new-chat`. Orca's own first line ("My name is …") may stay. Read back the whole file and compare it with the intended text.
2. Use `agents.super.tier` from the workspace configuration (default `standard`) and resolve the bot provider's model from `tiers[provider][tier].model`. Subs default to `standard`. For a Claude bot, write `<bot home>/.claude/settings.json` with `scripts/render.sh templates/bot-claude-settings.json "<out>" "<workspace>"` (it fills the skill folder, bash and workspace placeholders), then substitute the resolved model in `model`. Check that this file in the bot home parses and includes the hooks and `statusLine`. The hooks bind the current chat at once, so the guard can refuse the next command. For a Codex bot, select the resolved Codex model in Orca's bot settings.
3. Start its Home Chat again so it reads both: `bash "{skill folder}/scripts/orca.sh" "{workspace}" bot new-chat --bot "<name>"`.
4. Add `"bot": "<name>"` (the bot's name in Orca) to the workspace's `.orchestrator.json` and commit it: `scripts/resume.sh` reads it to schedule the usage-limit wake in the bot's chat. A terminal super has no such field. The user tells it, in its chat, to take the super role. It checks the lock, takes it if it is free or gone, and records the decision.
5. It turns every question to the user that `state/focus.md` lists as open into a `needs-you` item, and writes the item number next to it: a question asked in a terminal super's conversation does not reach the bot's chat.
6. Offer a folder install of `orchestrator-status`, unless a recorded decision already settles it (`workspace-setup.md`, "Offer the status plugin"). The user approves it, reviews new files and runs updates.

**Its avatar.** The default is `templates/avatar-orca-pixel.png` (pixel art: an orca conducting Claude, Codex and Gemini from a podium; `.svg` next to it), chosen by the user. `templates/avatar-euler.png` is an alternative, and so is any picture of the user's. A new bot starts with one of Orca's mascots (`bot.json`: `"avatar": "mascot:…"`), and no `orca bot` command sets an avatar. Verified with the user (Orca 1.4.266):

1. The user uploads any picture once as the bot's avatar in Orca. `bot.json` then says `"avatar": "upload:<hash>"`, and the picture is `<bot home>/avatar.png`.
2. Copy the chosen PNG over `<bot home>/avatar.png` and restart Orca: the new picture shows; the hash does not need to change.

Moving an existing terminal super to a bot is the same, after the terminal super has committed and removed its lock (or is gone).

## One chat per orchestrated task

A super bot may give an orchestrated task its own chat, so the user can follow a long task apart from the Home Chat, which stays for the user.

The command, with its flags, is in `communication.md`, "A super bot's own task chats". It starts a new chat on the bot, titled from the subject; the Home Chat stays for the user.

`orca.sh "{your folder}" bot chats` lists the bot's chats; the id in its first column is the only thing the chat flag takes. The chat you send from is refused and nothing is sent.

- **Use it** for a long task the user wants followed on its own. **Do not** for a short question: the Home Chat is enough.
- Mail about one of the bot's items goes to the chat that owns it (`--item "<n>"`, in `communication.md`).
- This is for the bot's own chats. A sub is addressed by its `orca_session_id:` (`communication.md`).
- A single bot with modes (one chat per mode, in `SOUL.md`) was considered and left for after the alpha; the alpha keeps the dedicated bot `super-orchestrator`.

To verify (not tested live): that the reload hook runs at the start of such a chat, and that the lock and `state/focus.md` stay consistent when two chats of the same bot act. Until then, the task's chat reads `state/focus.md` before acting and leaves the lock to whichever chat holds it.
