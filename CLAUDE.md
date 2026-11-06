@README.md

## Rules for agents

- Deploy only through the `publish-site` skill, and only when Jack asks.
  `scripts/deploy.sh` pushes to GitHub and rebuilds production.
- Never print, copy or commit `bookclub.env` or any value from it. When
  checking it on the server, compare keys only.
- Don't run `docker system prune -a` (or `docker builder prune` without a cap)
  on the server: it empties the build cache, so the next deploy rebuilds and
  restarts every site. `deploy.sh` already trims the cache.
- `DEPLOY.md` is the source of truth for how deploying works. If what you find
  contradicts it, say so and offer to update it.
