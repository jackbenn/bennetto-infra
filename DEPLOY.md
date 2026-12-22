# Deploying bennetto.com

Everything on bennetto.com runs as one Docker Compose stack on a single EC2
host, built from this repo. Each site is a git submodule here, with one checkout
of each.

## What runs where

| Submodule | Compose service(s) | Served at | Build | Migrations | Before deploying |
|---|---|---|---|---|---|
| `website` | none, bind-mounted into `nginx` | `bennetto.com/` | none: static files, live as soon as the server pulls | none | none |
| `gengo` | `gengo-web`, `gengo-ws` | `bennetto.com/gengo/`, websocket at `/gengo/ws` | `docker/gengo-*.Dockerfile` | none | none |
| `taking_the_story` | `taking-the-story` | `bennetto.com/story/` | `docker/taking-the-story.Dockerfile` | none: SQLite in volume `taking_the_story_data`, schema created on startup | none |
| `set_game` | `set-game` | `bennetto.com/set/`, websocket at `/set/ws/` | `docker/set-game.Dockerfile` | none: SQLite in volume `set_game_data`, schema created on startup | run `pytest` |
| `football-graphs` | none, `web/` bind-mounted into `nginx` | `bennetto.com/football/` | none: static files, live as soon as the server pulls. The game files are not in git: `scripts/fetch-football.sh`, run daily at 11:00 UTC by cron, fetches them from the repo's GitHub release `games` into `/var/www/football-games`, also bind-mounted | none | none |
| `bookclub` | `bookclub` | `bookclub.bennetto.com` | `bookclub/Dockerfile` | `alembic upgrade head` on every container start | run `pytest` if the repo has tests; any new env var must be added to `bookclub.env` on the server *before* deploying |

nginx routes requests by host and path (`nginx/conf.d/`). Secrets for bookclub
live in `bookclub.env` beside `docker-compose.yml` on the server. That file is
not in git, and `bookclub/infra/bookclub.env.example` lists the keys.

The deploy script reaches the server through an SSH alias named `website` in
`~/.ssh/config`:

```
Host website
  HostName <the EC2 instance; bennetto.com resolves to it>
  User ubuntu
  IdentityFile <the instance's key>
```

football-graphs' game files are built by a GitHub Actions workflow in that repo,
not on the server. Its log on the server is `/tmp/fetch-football.log`; to fetch
at once, run `~/bennetto-infra/scripts/fetch-football.sh` there.

To run the whole stack locally over HTTP at `http://localhost:8080`:
`docker compose -f docker-compose.yml -f docker-compose.local.yml up`.

## Making a change to a site live

1. In the submodule, commit the change. Pushing it is optional, because the
   script pushes any submodule that is ahead of its origin.

2. From `bennetto-infra`, run `scripts/deploy.sh`.

   You do **not** need to bump the submodule pointer yourself. The script, in
   order:
   - Stops if any submodule has a merge conflict (`U` in `git submodule status`).
   - Warns about uncommitted changes in a submodule. Only commits get deployed.
   - Fetches every submodule's remote.
   - For each submodule: pushes it if it is ahead of origin, fast-forward pulls
     it if it is behind, and **stops** if it has diverged (ahead *and* behind).
   - Stages the pointer of every submodule whose checked-out commit differs from
     the one recorded here. That covers drift from a manual pull too, not just
     what it pushed or pulled itself.
   - Commits those pointers (`update submodule pointers: <names>`).
   - Pushes `bennetto-infra`.
   - SSHes to `website`, runs `git pull --recurse-submodules` in
     `~/bennetto-infra`, then starts `docker compose up -d --build` detached
     (`nohup`, so it survives the SSH session ending). Build output goes to
     `/tmp/deploy.log` on the server.

   Only services whose image actually changed are recreated; the rest keep
   running, so a deploy that touches only one site leaves gengo games alone
   unless gengo changed. This relies on two things. The script exports
   `BUILDX_NO_DEFAULT_ATTESTATIONS=1` for the build: without it BuildKit gives
   every image a new ID on every build and every container restarts. And the
   server's build cache must survive: after a `docker system prune -a`, the
   next deploy rebuilds and restarts everything. The `Recreate` lines in
   `/tmp/deploy.log` show what restarted.

   To keep the small disk from filling, the script then trims the build cache
   to its most recently used 2 GB (`docker builder prune --max-used-space 2GB`)
   and removes dangling images. That keeps what the current images need, so
   **don't run `docker system prune -a` by hand** to free space. If the disk is
   still short, lower the cap or prune the build cache the same way.

   Container logs (`docker compose logs`) are capped too, in
   `docker-compose.yml`: three files of 10 MB per container, so about 180 MB at
   most across the six.

3. Watch the build: `ssh website tail -f /tmp/deploy.log`. It is done when
   compose reports each container `Started` or `Running`. Then check the site.

No separate migration step is needed. bookclub's Dockerfile CMD runs
`alembic upgrade head` before starting the server, so its migrations run on
every deploy. The other apps have no migrations.

## Adding a new site

`deploy.sh` handles changes to existing sites. A new one needs a few steps of
its own, because the server has never seen its submodule.

1. Create the site's GitHub repo (public, so the server can pull it without
   credentials), commit the site there and push.

2. In `bennetto-infra`, add it as a submodule:
   `git submodule add https://github.com/jackbenn/<repo> <folder>`. This works
   on a folder that is already a git repo, too.

   Then regenerate the registry, so curator and the other `~/git` tools know
   the site exists (curator shows only the backlogs `PROJECTS.yaml` lists):
   `python3 ~/git/.claude/skills/project-registry/generate.py`. Commit
   `~/git/PROJECTS.yaml` in `~/git`, after Jack has seen the diff.

3. Wire it in, in this repo:
   - a Dockerfile in `docker/`, unless the site is static or carries its own
   - a service in `docker-compose.yml`, any volume it needs, and the service
     under nginx's `depends_on`
   - its routes in **both** `nginx/conf.d/default.conf` and
     `nginx/local.conf.d/default.conf`
   - a row in the table in `README.md` and in "What runs where" above

   Commit and push.

4. On the server, fetch the new submodule:

   ```
   ssh website 'cd ~/bennetto-infra && git pull && git submodule update --init <folder>'
   ```

   `deploy.sh` runs `git pull --recurse-submodules`, which updates submodules
   the server already has but does not clone a new one. Without this step the
   folder is empty and the build fails. A failed build stops before any
   container is recreated, so the other sites keep running.

5. Run `scripts/deploy.sh`.

6. Reload nginx, so it picks up the new routes:

   ```
   ssh website 'cd ~/bennetto-infra && docker compose exec nginx nginx -t && docker compose exec nginx nginx -s reload'
   ```

   The nginx config is bind-mounted, and Compose recreates the nginx container
   only when its service definition changes, not when files it mounts change.
   So nginx keeps serving the old routes, and the new path is a 404 until
   reloaded. The same applies to **any** change under `nginx/conf.d/`, not
   just a new site. `nginx -t` checks the config first; if it fails, nginx
   keeps running the old one.

7. Check that the new service is `Up` in `docker compose ps` and that its URL
   answers.

## Updating the Python base image

All four built images start from `python:3.11-slim` pinned to one digest
(`FROM python:3.11-slim@sha256:…`), so Docker Hub moving the tag changes
nothing here. That keeps deploys from rebuilding and restarting every site
whenever upstream publishes, and keeps old base images out of the build cache.
The cost is that security fixes in the base arrive only when you update it.

To update, roughly monthly or when a Python or Debian security fix matters:

1. `scripts/bump-python-base.sh` rewrites the `FROM` line in
   `docker/gengo-web.Dockerfile`, `docker/gengo-ws.Dockerfile`,
   `docker/taking-the-story.Dockerfile` and `bookclub/Dockerfile` to the tag's
   current digest. Keep all four on the same digest so they share its layers.
2. Commit `bookclub/Dockerfile` in bookclub, and the other three here.
3. Deploy when no one is playing gengo: every image rebuilds its `pip install`
   layer and every built service restarts.

## When the script stops

**A submodule has diverged from its origin.** Commits were made in this
checkout and different commits were pushed elsewhere. Reconcile in the
submodule, then deploy again:

```
cd <submodule>
git pull          # merge or rebase, resolve conflicts
git push
```

**A merge conflict in a submodule.** Finish or abort the merge in that
submodule first.

**`git push` of `bennetto-infra` is rejected.** Its origin has commits this
checkout lacks. The pointer commit is already made locally, so
`git pull --rebase` here and rerun the script.

**A submodule is on a detached HEAD.** `git submodule update` leaves submodules
detached, and then the ahead/behind check sees nothing to push or pull.
`git -C <submodule> switch main` before deploying.

## Reading `git submodule status`

```
cd bennetto-infra
git submodule status
```

The first character of each line:

- ` ` (space): the checkout matches the recorded pointer.
- `+`: the checked-out commit differs from what `bennetto-infra` has recorded.
  This is normal right after you commit in a submodule, and `deploy.sh` will
  record it. If you didn't just commit anything, check `git -C <submodule> log`
  for commits made in the submodule's clone that never reached its GitHub
  remote, or pushed there but never pulled back. Reconcile with a normal
  `git pull`/merge in that submodule before deploying.
- `-`: the submodule is not initialized. Run `git submodule update --init` and
  then switch it to `main`.
- `U`: a merge conflict.

## Rebuilding the server from scratch

### Firewall (EC2 security group)

The instance's inbound traffic is controlled by security group
`sg-0eea6124015052947` (named `launch-wizard-19`, VPC `vpc-9f5506fa`,
`us-west-2`), which nothing else uses. It should allow inbound only:

| Port | From | For |
|---|---|---|
| 22 | `0.0.0.0/0` (IPv4 only, deliberately) | SSH, including `deploy.sh` |
| 80 | `0.0.0.0/0` and `::/0` | HTTP, redirects and Let's Encrypt challenges |
| 443 | `0.0.0.0/0` and `::/0` | HTTPS |

Outbound is the default allow-all. Nothing else needs a port: the apps listen
only on Docker's internal network, reached through nginx.

When launching a new instance in the same region and VPC, choose **this
existing group** instead of letting the launch wizard create one. Elsewhere,
create a group with the rules above (INFRA-10 is a script for that).

### The instance

On a fresh Ubuntu EC2 instance:

```
git clone --recurse-submodules https://github.com/jackbenn/bennetto-infra.git
cd bennetto-infra
bash scripts/setup-server.sh      # Docker, certbot, jq, swap, journal cap, cron jobs
```

Then log out and back in for the docker group to take effect, and:

1. `cp bookclub/infra/bookclub.env.example bookclub.env` and fill in the real
   secrets.
2. Point DNS for `bennetto.com`, `www.bennetto.com` and `bookclub.bennetto.com`
   at the instance, and update the `website` SSH alias on your machine.
3. Run `./scripts/deploy.sh` from your machine, or
   `BUILDX_NO_DEFAULT_ATTESTATIONS=1 docker compose up -d --build` on the server
   (without the variable, every container restarts; see step 2 of "Making a
   change to a site live").
4. Once the sites answer on HTTP, run `bash scripts/issue-cert.sh` on the
   server. Renewal after that is the cron job that `setup-server.sh` installed.

   **Untested chicken-and-egg:** the prod nginx config listens on 443 with
   certificates under `/etc/letsencrypt/live/bennetto.com/`, so nginx probably
   won't start on a fresh host until those exist, and `issue-cert.sh` needs
   nginx serving the ACME challenge. Running `certbot certonly --standalone`
   with port 80 free, before the first `compose up`, is the likely way round.
   Verify that next time a server is built, and fix this note.

The SQLite databases live in the named volumes `taking_the_story_data` and
`bookclub_data`, and a new instance starts with them empty. To keep the data,
copy the volumes across before retiring the old instance.
