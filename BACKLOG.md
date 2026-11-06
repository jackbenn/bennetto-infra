# Backlog — bennetto-infra

Prefix: INFRA · Next ID: 12 · Schema: v1

## [INFRA-3] Don't restart a service that is in use without asking

- **Status:** idea
- **Priority:** P3
- **Size:** session
- **Depends on:** INFRA-1
- **Tags:** deploy
- **Related:** GENGO-2, GENGO-3, STORY-3

Brief downtime is fine for these sites, but restarting `gengo-ws` mid-game
throws away the game. The deploy should find out what it is about to restart and
check whether any of it is busy first.

**What to do:** before the real `up`, run `docker compose up -d --build
--dry-run` on the server to list the containers it would recreate. For each, if
the service declares a busy check (say a compose label such as
`bennetto.busy-check` naming a command to `docker compose exec`), run it. If a
service is busy, bring up everything else, then report it and wait or ask
before restarting that one. Sites opt in with one label, so new sites need no
change to `deploy.sh`. For gengo the check would ask the game server whether any
game has two connected players. That needs a small addition to
`gengo/server/server.py`, which GENGO-2's connection tracking would make
straightforward.

Depends on INFRA-1, because until then the dry run lists every container.

### Acceptance criteria
- [ ] Deploying while a gengo game is in progress does not restart `gengo-ws` without saying so
- [ ] Services with no busy check deploy exactly as now

### Notes
- 2026-11-04: Probably not needed once GENGO-3 and STORY-3 are done. Then a
  restart of `gengo-ws` is a few seconds' pause while the browsers reconnect,
  a taking_the_story round survives one, and bookclub keeps everything in its
  database. Drop this then, with that as the reason, unless a new site holds
  state only in memory.

## [INFRA-7] Fill in the README's Getting started

- **Status:** done
- **Priority:** unknown
- **Size:** quick
- **Depends on:** none
- **Tags:** docs, baseline
- **Related:** META-6
- **Commits:** ebfaabc

project-init (2026-10-27) wrote a skeleton `README.md` with TODOs. Fill it in
with META-6's `repo-docs` skill: the submodule layout (one checkout of each
site, under this repo), local runs with `docker-compose.local.yml`, deploying
through the `publish-site` skill and `scripts/deploy.sh`, and what is not in
the repo (the EC2 server, certificates, secrets). Point at `DEPLOY.md` rather
than repeating it.

### Notes
- 2026-11-06: Done with `repo-docs`. Also added `CLAUDE.md` (agent rules plus
  `@README.md`) and put `bookclub.env` in `.gitignore`. The local run was
  verified in a fresh clone; Ctrl-C to stop was not tested.

## [INFRA-10] Script to create and check the EC2 security group

- **Status:** idea
- **Priority:** unknown
- **Size:** quick
- **Depends on:** none
- **Tags:** security, server
- **Related:** INFRA-6

The security group's rules live only in AWS and in the table in `DEPLOY.md`
("Firewall (EC2 security group)"). Moving to another region or VPC means
recreating them by hand, and nothing notices a stray rule: port 5000 stayed
open for months after Flask stopped serving it directly (INFRA-6).

**What to do:** add `scripts/security-group.sh`, using the AWS CLI. With no
arguments it creates a properly named group (say `bennetto-web`) in a given
VPC with exactly the rules in `DEPLOY.md`. With `--check <group-id>` it lists
any rule missing from, or extra to, that list and exits non-zero if there are
any. Keep the rule list in one place in the script, and point `DEPLOY.md`'s
table at it (or generate the table from it).

### Acceptance criteria
- [ ] `scripts/security-group.sh --check sg-0eea6124015052947` reports no differences
- [ ] Creating a group with the script in a scratch VPC gives exactly the rules in `DEPLOY.md`
