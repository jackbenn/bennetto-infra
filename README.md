# bennetto-infra

Docker Compose infrastructure for bennetto.com

Everything on bennetto.com runs as one Docker Compose stack on a single EC2
host, built from this repo: nginx in front, and a container for each site that
needs one. Each site is its own repo, included here as a git submodule:

| Submodule | Served at |
|---|---|
| `website` | `bennetto.com/` (static) |
| `gengo` | `bennetto.com/gengo/` (Flask, plus a websocket game server) |
| `taking_the_story` | `bennetto.com/story/` |
| `set_game` | `bennetto.com/set/` |
| `football-graphs` | `bennetto.com/football/` (static) |
| `bookclub` | `bookclub.bennetto.com` |

This is the only checkout of each site: work on a site in its folder here,
not in a second clone elsewhere. [`DEPLOY.md`](DEPLOY.md) has the details per
site (services, builds, migrations, checks before deploying).

The rest of the repo:

- `docker-compose.yml`: the production stack; `docker-compose.local.yml`
  overrides it for a local run.
- `docker/`: Dockerfiles for the sites that don't carry their own (bookclub
  does).
- `nginx/conf.d/`: the production routing and TLS; `nginx/local.conf.d/`: the
  HTTP-only routing for a local run.
- `scripts/`: `deploy.sh` (deploy), `setup-server.sh` and `issue-cert.sh`
  (building a server), `fetch-football.sh` (football-graphs' daily game files),
  `bump-python-base.sh` (updating the pinned Python base image).

## Getting started

Working on one site is usually done with that site's own README. The full stack
locally is for checking how the sites fit together (nginx routing, the
Dockerfiles) before deploying.

### Setup

You need git and Docker with Compose v2 (Docker Desktop on a Mac).

```
git clone --recurse-submodules https://github.com/jackbenn/bennetto-infra.git
cd bennetto-infra
```

In an existing clone, `git submodule update --init` fetches any submodule that
is missing.

Compose won't start without `bookclub.env`, which holds bookclub's secrets on
the server. For a local run, a copy of the example with its placeholder values
is enough (it is git-ignored):

```
cp bookclub/infra/bookclub.env.example bookclub.env
```

The local football page reads game files from `football-graphs/games/`, which
that repo's build writes (see its README). Without them `/football/` loads
with no games; everything else works.

### Run

```
docker compose -f docker-compose.yml -f docker-compose.local.yml up --build
```

The first build takes a few minutes. Then open
[http://localhost:8080](http://localhost:8080): the home page, `/gengo/`,
`/story/`, `/set/` and `/football/`. bookclub's container starts but is not routed
locally, since it lives on its own subdomain. Stop with Ctrl-C, or
`docker compose down` from another terminal. The local databases are empty
Docker volumes, separate from the server's.

### Test

This repo has no tests of its own; each site's are in its repo. The local run
above is the check that the stack builds and routes.

### Not in this repo

- **The server**: one EC2 instance, reached as the SSH alias `website` (see
  `DEPLOY.md` for the `~/.ssh/config` entry), with its firewall in an EC2
  security group (listed in `DEPLOY.md`).
- **Secrets**: `bookclub.env` on the server. `bookclub/infra/bookclub.env.example`
  lists the keys.
- **TLS certificates**: Let's Encrypt, in `/etc/letsencrypt` on the server, from
  `scripts/issue-cert.sh` and renewed by cron.
- **Data**: the SQLite databases for bookclub, taking_the_story and set_game live in
  Docker volumes on the server, and football-graphs' game files come from that
  repo's GitHub release `games`.

## Deploying

Commit the change in the site's folder, then run `scripts/deploy.sh` from here.
It pushes what needs pushing, records the submodule pointers, and rebuilds the
stack on the server. Only services whose image changed restart. `DEPLOY.md` is
the full description, including what to do when the script stops, and how to
build a new server.
