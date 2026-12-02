# Agent user: Devin and the conductor without access to the owner's keys

Devin's `--sandbox` and Claude Code's sandbox both read the whole disk except the
paths a deny rule names, and the owner's account is in `docker`, `lxd`, `libvirt`
and `sudo`, each of which is root-equivalent (`docker run -v /:/host`). So no tool
setting keeps an agent that runs as the owner away from the owner's keys. In v1.6
Task 17 Devin's sandbox read `.env`.

The fix is an OS boundary: the agents run as a separate user, `bgagent`, that can
reach only its own home. The owner's home stays `750` and `bgagent` is in none of
the owner's groups, so `~/.ssh`, `~/.npmrc`, `~/.docker`, `~/.claude`, the repo's
`.env` and the App key are unreadable to it. Nothing depends on a deny list
staying complete.

## What `bgagent` gets

| Folder or right | Why |
|---|---|
| `/home/bgagent/babelgate` | its own clone of the repo |
| `/home/bgagent/babelgate-conductor` | session prompts, outputs, conductor logs (`devin.sh` writes there) |
| its own Devin, Claude Code, Codex logins | each CLI needs one; they are the agent's, not the owner's |
| `/home/bgagent/babelgate/.env` | the agent's OWN provider keys: spend-limited, never the owner's |
| `sudo /usr/local/sbin/babelgate-app-token` (no arguments) | mints a 1-hour GitHub App token; the App key stays root-only |
| rootless Docker | gate F and Docker builds, without the root-equivalent docker group |

Any key that code an agent can run is able to use can also be printed by that
agent. No setup prevents that. So `bgagent`'s provider keys are separate and
capped: when one leaks, revoke that one cheap key.

## Setup (owner)

1. Review `setup.sh` and `verify.sh`, then run:
   ```
   sudo scripts/conductor/agent-user/setup.sh
   ```
   It ends with `VERIFY: PASS` (every owner secret `BLOCKED`, sudo limited to the
   broker, the token cache fresh, Docker rootless and unable to mount your home).
   Re-run it after `app-token.sh` changes: the broker uses a root-owned copy.
2. Install the tools as `bgagent` (your Node, Devin and Claude Code live in your
   home, which `bgagent` can't read):
   ```
   sudo -iu bgagent
   curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash
   . ~/.nvm/nvm.sh && nvm install 24 && nvm install 22 && nvm alias default 24
   npm install -g @anthropic-ai/claude-code @openai/codex
   ```
   Install the Devin CLI the way you installed it for your account, then log in
   to Devin (`devin`) and Claude Code (`claude`). Set Devin's `model` in
   `~/.config/devin/config.json`; `devin.sh` pins `--model` anyway.
3. Give `bgagent` its own keys in `/home/bgagent/babelgate/.env`: a new
   OpenRouter key with a credit limit, and free-tier keys elsewhere. Never copy
   your own `.env`.
4. Start the conductor as `bgagent` (`sudo -iu bgagent`, then
   `cd ~/babelgate && claude`), or run T3 Code's server as `bgagent` and link
   it as an environment. The T3 route is untested.
5. Rotate the keys agents could read before this setup: the provider keys in
   your `.env` and the npm token in `~/.npmrc`.

## Checking later

```
sudo -iu bgagent env OWNER_HOME=$HOME bash ~/babelgate/scripts/conductor/agent-user/verify.sh
```

## How the token reaches sandboxed sessions

Inside Devin's or Claude Code's sandbox `sudo` cannot elevate (no-new-privileges).
So the `babelgate-app-token.timer` user unit runs `app-token.sh` every 10 minutes
outside any sandbox. It mints through the broker when less than 25 minutes are left,
and writes `~/.cache/babelgate-conductor/token.json`. `app-token.sh` reads that
cache first, so `gh`, `git push` and the status comments work from a sandbox; a
cached token always has at least 15 minutes left.
