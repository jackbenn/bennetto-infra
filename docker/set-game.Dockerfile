FROM python:3.11-slim@sha256:db20d8506e2f15b6db39b40b6015ca46bae855dec6dd326d462cfe79ae972893

WORKDIR /app

COPY set_game/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY set_game/ .

RUN mkdir /data

# DB_PATH is "set_game.db" (relative) in main.py. Symlink it to /data so it
# lands in the named volume and survives rebuilds.
CMD ["sh", "-c", "ln -sfn /data/set_game.db /app/set_game.db && exec uvicorn main:app --host 0.0.0.0 --port 8000 --root-path /set"]
