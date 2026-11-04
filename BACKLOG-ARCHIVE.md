# Backlog archive — bennetto-infra

Prefix: INFRA · Archive of: BACKLOG.md · Schema: v1

## [INFRA-1] Stop every deploy from recreating every container

- **Status:** done
- **Priority:** P3
- **Size:** quick
- **Depends on:** none
- **Tags:** deploy, bug
- **Commits:** 40e95da

`deploy.sh` runs `docker compose up -d --build`, and on the server every built
service gets a new image ID on every build, even when every layer is cached. The
cause is the provenance attestation BuildKit adds by default, which is
regenerated each build. Compose then recreates every container, restarting all
the sites, and in particular ending every gengo game in progress.

Verified 2026-10-25 on the server: two back-to-back `docker compose build
bookclub` runs with nothing changed gave different image IDs; with
`BUILDX_NO_DEFAULT_ATTESTATIONS=1` exported they gave the same ID. Both deploys
that day recreated bookclub and taking-the-story though neither had changed.

**What to do:** export `BUILDX_NO_DEFAULT_ATTESTATIONS=1` for the remote
`docker compose up` in `scripts/deploy.sh` (or set the equivalent in the compose
file, if Compose supports it for these builds). Docker's own cache then decides
what restarts, which keeps working as sites are added, with no
submodule-to-service map to maintain. Update `DEPLOY.md` to say only changed
services restart.

### Acceptance criteria
- [x] A deploy that changes only one site recreates only that site's containers (check the `Recreate` lines in `/tmp/deploy.log`)
- [x] A deploy with no changes recreates nothing

### Notes
- 2026-11-01: tried the compose-file route first, so manual `docker compose up`
  runs would be covered too. On the server (Compose v5.1.1, buildx v0.31.1,
  containerd snapshotter), `build: provenance: false` and `provenance: false` +
  `sbom: false` both still gave a new bookclub image ID every build;
  `BUILDX_NO_DEFAULT_ATTESTATIONS=1` gave the same ID three times. So the
  variable is exported in `scripts/deploy.sh`, and `DEPLOY.md`'s manual
  command now includes it.
- 2026-11-01: the first deploy after this still recreates every service, since
  the earlier images were built with attestations.
- 2026-11-01: deployed 40e95da with the gengo and taking_the_story pointers
  (bc0b103); as expected it recreated all four built services. An immediate
  second deploy with no changes recreated nothing: every container `Running`.
  The single-site criterion is still to check, on the next real deploy that
  changes one site.
- 2026-11-01: Verified on the deploy of 1a60dcd, which changed only gengo
  (GENGO-8): `/tmp/deploy.log` shows `Recreate` for `gengo-web` and
  `gengo-ws` only; `bookclub`, `taking-the-story` and `nginx` stayed
  `Running`, with their creation times unchanged. Also seen at 00:00 UTC that
  day: `gengo-web` alone was rebuilt and recreated with no gengo change, most
  likely because INFRA-5's first cache trim (1 GB) evicted its layers and the
  rebuild re-ran an unpinned `pip install` (gengo's `requirements.txt` pins
  nothing). Not confirmed. INFRA-9 pins the base image but not the packages.

## [INFRA-2] Rebuild gengo-ws only when the game server's code changes

- **Status:** done
- **Priority:** P3
- **Size:** quick
- **Depends on:** INFRA-1
- **Tags:** deploy, docker
- **Related:** GENGO-3, INFRA-5
- **Commits:** 361a129, 3c9ad33

`docker/gengo-ws.Dockerfile` copies the whole `gengo/` folder, so a change to a
template, the CSS or the Brython client scripts rebuilds the game server image
and restarts it, ending games, though the game server never uses those files.

**What to do:** copy only what `start_server.py` imports: `start_server.py`,
`gengo/__init__.py`, `gengo/server/` and `gengo/src/`. Then front-end changes
restart only `gengo-web`.

While rewriting the Dockerfile, consider having `gengo-web` and `gengo-ws` share
their `pip install` layer through a common build stage. Each now installs
nearly the same requirements on its own, about 110 MB apiece in the image and
in the build cache (measured 2026-11-01, see INFRA-5).

### Acceptance criteria
- [x] A deploy that changes only files under `gengo/app/` leaves `gengo-ws` running (not recreated)
- [x] `gengo-web` and `gengo-ws` share their `pip install -r requirements.txt` layer
- [x] Changing only gengo's docs, backlog or tests leaves both gengo images unchanged

### Notes
- 2026-11-03: `gengo-ws.Dockerfile` now copies only `start_server.py`,
  `gengo/__init__.py`, `gengo/server/` and `gengo/src/`. The shared layer needed
  no build stage: BuildKit shares any layer whose steps match up to that point,
  so `gengo-web` now installs `requirements.txt` in a step identical to
  `gengo-ws`'s and adds `gunicorn` in a step of its own. Tested on the server in
  a scratch Compose project (`infra2test`, since removed): a rebuild with
  nothing changed kept both image IDs; changing `gengo/app/templates/index.html`
  changed `gengo-web`'s ID and left `gengo-ws`'s alone; the images share 7
  layers, the `pip install` included; `gengo-ws` starts and keeps running, and
  `gengo.app.routes` imports in `gengo-web`. The deploy criterion is still to
  check on the first real front-end-only gengo deploy. The first deploy with
  these Dockerfiles recreates both gengo containers once.
- 2026-11-03: added `docker/gengo-web.Dockerfile.dockerignore`, which BuildKit
  applies to that build only (the context is the repo root, shared with
  taking-the-story). It allows only `gengo/requirements.txt` and `gengo/gengo/`,
  less `test/` and `__pycache__`. Tested the same way: changing gengo's
  `BACKLOG.md`, `README.md` and a test left both image IDs alone; a template
  change still rebuilt `gengo-web`. The image serves `/gengo/` and its CSS,
  image and Brython files (200).
- 2026-11-03: deployed 361a129 and 3c9ad33 (pointer commit 0513b3d). As
  expected, both gengo containers were recreated once and nothing else was;
  every `pip install` step was `CACHED`. `/gengo/` and its static files answer
  200 and `/gengo/ws` completes the websocket handshake (101). The remaining
  criterion waits for the first front-end-only gengo deploy.
- 2026-11-03: deployed gengo 91ed4e5, a comment-only change to
  `gengo/app/static/css/default.css` made to test this (pointer commit
  ccafda3). Only `gengo-web` was recreated; `gengo-ws` and the rest stayed
  `Running` (gengo-ws up 13 hours). The new CSS is served and `/gengo/`
  answers 200.

## [INFRA-4] gengo-ws prints nothing to `docker compose logs`

- **Status:** done
- **Priority:** P3
- **Size:** quick
- **Depends on:** none
- **Tags:** logging, docker
- **Commits:** 3468db3

While diagnosing the "Loading…" outages, `docker compose logs gengo-ws` was
empty, though the server `print`s each action it receives. Python fully
buffers stdout when it is not a terminal, so the output never reaches Docker.
Its `logging` calls are at INFO, below the default WARNING level, so they are
dropped too.

**What to do:** set `ENV PYTHONUNBUFFERED=1` in `docker/gengo-ws.Dockerfile`
(and in `gengo-web`'s for consistency), and consider configuring logging at INFO
in `start_server.py`.

### Acceptance criteria
- [x] Opening `/gengo/` produces a line in `docker compose logs gengo-ws`

### Notes
- 2026-11-03: set `ENV PYTHONUNBUFFERED=1` in both gengo Dockerfiles, after the
  `pip install` steps so the cached layers stay valid. Tested in a scratch
  container on the server: `docker logs` showed `Starting gengo server`, then
  `list games` and `games:  []` for a `list games` request, which is what
  opening `/gengo/` sends.
- 2026-11-03: left logging at the default WARNING. Everything logs through the
  root logger, so INFO would also log the engine's per-move chatter in
  `gengo/src/gengo.py` (liberties, group merges), and `gengo.py:471` passes an
  extra argument to `logging.info`, which logs a formatting error each time at
  INFO. INFO for the server only would mean a named logger in
  `gengo/server/server.py`, a gengo change, perhaps with a `--log-level` flag.
- 2026-11-03: deployed 3468db3 (with 7b7b85b). Sending `list games` over
  `wss://bennetto.com/gengo/ws`, as the `/gengo/` page does, logged
  `list games` and `games:  []` in `docker compose logs gengo-ws`. The log also
  showed a `ConnectionClosedError` traceback from `get_connection`
  (`server.py:257`) for a client that connected and left without sending
  anything: harmless, but noise that a gengo fix could catch.

## [INFRA-5] Keep the server's Docker build cache

- **Status:** done
- **Priority:** unknown
- **Size:** quick
- **Depends on:** none
- **Tags:** docker, server
- **Related:** INFRA-1, INFRA-8, INFRA-9
- **Commits:** 111104d, 043f061

The server's shell history shows `docker system prune -a` run several times,
presumably to free disk: the root volume is 11 GB and was 75% full on
2026-10-25. That deletes the whole build cache, so the next deploy rebuilds every
image from scratch (the Oct 25 deploy rebuilt even bookclub's `apt-get` layer)
and recreates every container, undoing INFRA-1.

The instance is a t3.micro and Jack doesn't want to keep much, so the fix is to
bound the cache rather than grow the volume. On 2026-11-01 the disk was 79%
full (2.3 GB free). Docker took about 4.5 GB: the five current images about
1.3 GB and the build cache 3.2 GB. Only 0.70 GB of that cache had been used
by that day's builds; the rest was 0.68 GB last used a week before, 1.27 GB three
to five weeks before and 0.53 GB two months before, mostly superseded `pip
install` layers.

**What to do:** at the end of the remote build in `scripts/deploy.sh`, run
`docker builder prune` capped at about 2 GB, plus `docker image prune -f`. The
cache only grows on a build, so pruning right after one needs no cron job. Cap
by size, which evicts least recently used entries, rather than by age (`--filter
until=168h`), which would keep a busy week's cache regardless of size and drop
an untouched site's cache even when there is room. Not BuildKit's GC in
`/etc/docker/daemon.json`: enabling it restarts the daemon and every container.

Before writing it, check on the server (`docker builder prune --help`) which flag
means "prune least recently used until under N": Docker has been replacing
`--keep-storage` with `--max-used-space` and `--reserved-space`, which mean
different things. Note the policy in `DEPLOY.md`, with a warning not to run
`docker system prune -a` by hand.

### Acceptance criteria
- [x] After a deploy, `docker buildx du` reports at most about 2 GB of build cache
- [x] A deploy straight after a pruning deploy, with no changes, still recreates nothing and rebuilds nothing (every step `CACHED` in `/tmp/deploy.log`)

### Notes
- 2026-11-01: deployed 111104d. The prune removed 2.1 GB, leaving 1.07 GB
  (`1GB` is read as 1 GiB); root volume went from 76% to 58% full and nothing
  restarted. But the next no-change deploy rebuilt gengo-web's `pip install`
  layer and recreated gengo-web: the cap had evicted a layer a current image
  needs. The measure that suggested 1 GB (0.70 GB used that day) undercounted;
  the cache after that rebuild was 1.22 GB. The cap needs raising, with room to
  spare.
- 2026-11-01: of that 1.22 GB, about 620 MB is what current images need (430 MB
  of `pip install` layers, 190 MB of `python:3.11-slim`); about 525 MB is two
  older base-image versions and library layers built on them. The prune kept
  some 3-week-old entries while evicting a needed one, so BuildKit's
  last-used order is not fully reliable. Raised the cap to 2 GB: room for
  what is needed plus about one stale generation. Shrinking the cache itself is
  INFRA-9 (pin the base) and INFRA-2 (shared gengo layer).
- 2026-11-01: deployed 043f061. Every `RUN`/`COPY` step `CACHED`, nothing
  recreated, cache 1.22 GB with nothing pruned; root volume 59% full. Caveat:
  this run was under the cap, so it does not show that a real prune at 2 GB
  keeps every needed layer. That will first be tested when the cache next
  passes 2 GB, most likely after a base-image update (INFRA-9). If a
  no-change deploy then rebuilds something, reopen this.

## [INFRA-6] Remove the open port 5000 from the EC2 security group

- **Status:** done
- **Priority:** unknown
- **Size:** quick
- **Depends on:** none
- **Tags:** security, server

The instance's security group (`launch-wizard-19`, `sg-0eea6124015052947`) still
allows inbound TCP 5000 from anywhere (rule `sgr-0c815ae459449a286`). Nothing
listens there: `gengo-web` is only `expose`d to nginx. It is left over from
running Flask directly. Port 8765 was closed on 2026-10-25 (commit `5758fb0`
and the security group rule removed).

**What to do:** revoke the rule, and check that nothing else in the group is
unused.

### Acceptance criteria
- [x] The security group allows inbound only 22, 80 and 443

### Notes
- 2026-11-03: nothing listened on 5000 and the group is attached only to
  `i-02521ba84717051f6`, so Jack revoked `sgr-0c815ae459449a286`. Inbound is
  now 22 (IPv4), 80 and 443 (IPv4 and IPv6); the other rules are all in use.
  Port 5000 now times out from outside; the sites and SSH still answer.

## [INFRA-8] Cap the systemd journal on the server

- **Status:** done
- **Priority:** unknown
- **Size:** quick
- **Depends on:** none
- **Tags:** logging, server
- **Related:** INFRA-5
- **Commits:** 4b584a5

On 2026-11-01 `/var/log/journal` was 456 MB of the 11 GB root volume (79%
full). `journald.conf` sets no limit, so the default applies: 10% of the
filesystem, about 1.1 GB here, so it can still roughly double.

**What to do:** add a drop-in such as `/etc/systemd/journald.conf.d/size.conf`
with `SystemMaxUse=` set to something small (100–200 MB), restart
`systemd-journald`, and vacuum the existing journal down to it
(`journalctl --vacuum-size=`). Write the drop-in from `setup-server.sh` so a
rebuilt server gets it too, and mention it in `DEPLOY.md`.

### Acceptance criteria
- [x] `journalctl --disk-usage` reports no more than the cap
- [x] `setup-server.sh` writes the drop-in

### Notes
- 2026-11-01: capped at 150M (`/etc/systemd/journald.conf.d/size.conf`) and
  applied on the server. Restarting journald alone brought it from 456 MB to
  137 MB; root volume went from 79% to 76% full.

## [INFRA-9] Pin the Python base image

- **Status:** done
- **Priority:** unknown
- **Size:** quick
- **Depends on:** none
- **Tags:** docker, server
- **Related:** INFRA-5
- **Commits:** 6f7dee3

All four built images start `FROM python:3.11-slim`, a tag Docker Hub moves
every week or two. Each time a deploy pulls a new version, every `pip install`
layer on top is invalidated and rebuilt, which restarts every site, and the old
base and its layers linger in the build cache: on 2026-11-01 the cache held
three versions of the base, about 525 MB of it stale.

**What to do:** pin by digest (`FROM python:3.11-slim@sha256:…`) in
`docker/gengo-web.Dockerfile`, `docker/gengo-ws.Dockerfile`,
`docker/taking-the-story.Dockerfile` and `bookclub/Dockerfile` (a submodule, so
a bookclub commit), all to the same digest so they share the layers. Updating
the base then becomes a deliberate step, done for security fixes; note in
`DEPLOY.md` how and how often, and perhaps a small script that bumps all four.

### Acceptance criteria
- [x] All four Dockerfiles use the same pinned digest
- [x] `DEPLOY.md` says how to update the base image
- [x] Deploying the pins rebuilds and restarts nothing

### Notes
- 2026-11-03: pinned all four to `sha256:db20d8506e2f…`, the index digest
  Docker Hub served for `3.11-slim` that day and the base all four running
  images were already built on. Added `scripts/bump-python-base.sh`, which reads
  the tag's digest from Docker Hub with curl (no local Docker needed) and
  rewrites the four `FROM` lines; it is idempotent. `DEPLOY.md` has an
  "Updating the Python base image" section. A scratch build on the server was
  fully `CACHED` and matched the live images in layers and config; the IDs
  differed only by Compose's labels, which plain `docker build` leaves off, so
  the deploy should recreate nothing.
- 2026-11-03: deployed, with bookclub's pin as bookclub commit 77e4274
  (pointer commit cb06a93). Every `RUN`/`COPY` step
  `CACHED`, every container `Running`, none recreated; all sites 200.

## [INFRA-11] Cap the containers' Docker logs

- **Status:** done
- **Priority:** unknown
- **Size:** quick
- **Depends on:** none
- **Tags:** logging, docker, server
- **Related:** INFRA-4, INFRA-5, INFRA-8
- **Commits:** 7b7b85b

Docker's default `json-file` log driver keeps a container's whole log until the
container is recreated. On 2026-11-03 nginx's log, which has every request, was
35 MB after 12 days (about 90 MB a month), and nginx is almost never recreated.
INFRA-4 makes gengo-ws log too.

**What to do:** set `logging` on every service in `docker-compose.yml`, through
one `x-logging` anchor: `json-file` with `max-size: 10m` and `max-file: 3`,
about 150 MB at most across the five containers. A compose file rather than
`/etc/docker/daemon.json`, which would need a daemon restart and would apply
only to containers created afterwards anyway. Note the cap in `DEPLOY.md`.
Applying it recreates every container once.

### Acceptance criteria
- [x] `docker inspect` shows `max-size: 10m` and `max-file: 3` on every running container
- [x] `docker compose logs` still works for each service

### Notes
- 2026-11-03: validated the compose file on the server (`config`, printing only
  the logging settings, and `up --dry-run`, which listed all five containers to
  recreate) without touching the live ones.
- 2026-11-03: deployed 7b7b85b. All five containers were recreated and
  `docker inspect` shows `json-file` with `max-file:3 max-size:10m` on each;
  `docker compose logs` works; every site answers 200. nginx's log restarted
  from 35 MB to 8 KB.
