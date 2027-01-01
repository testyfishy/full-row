# Your server

The app keeps your catalog on a small server that you run at home. It is one Docker container and uses about 100 MB of memory.

## Start the server

You need a machine with Docker.

```sh
git clone https://github.com/testyfishy/personal-library
cd personal-library
cp .env.example .env
openssl rand -hex 12        # paste the result into .env as API_TOKEN
mkdir -p data backups && sudo chown -R 1000:1000 data backups
docker compose up -d --build
```

Open `http://127.0.0.1:8080` on that machine and create your sign-in. It asks for `API_TOKEN` once, to prove the server is yours. If you use Tailscale and put your login in `TAILSCALE_OWNER`, your own devices skip that. Keep that value: it is the recovery key if you forget your password.

## Reach it from your phone

The server only listens on its own machine. [Tailscale](https://tailscale.com) is the simplest way to reach it from anywhere without opening it to the internet:

```sh
tailscale serve --bg --https=8480 http://127.0.0.1:8080
```

It prints an address like `https://server.your-tailnet.ts.net:8480`. Enter that in the app, then sign in. A reverse proxy with HTTPS works too.

## Signing in

- One username and password. Each device signs in once and stays signed in until you sign it out, or until it goes unused for 180 days.
- After the first device, a new one also needs a yes: it shows a number, and you tap the same number on a device that is already signed in. Keep the app or the web page open there; it asks by itself.
- Five wrong passwords stop new sign-ins for 15 minutes. Devices that are already signed in keep working.
- Lost a phone? Sign it out under Settings, then Devices and password, or on the web page under Server and backups. It deletes its copy of the catalog the next time it is online.
- Forgot the password, or no other device at hand? Choose "Forgot password" and use the recovery key. Every other device is signed out.
- The app can also ask for Face ID, Touch ID or your passcode when it opens. Turn that on in Settings.

To sign every device out from the server itself:

```sh
docker compose exec library python -m app.signin sign-out-all
```

To forget the password and create a new sign-in, without touching the catalog: `docker compose exec library python -m app.signin start-over`

## Backups

Each backup is checked after it is made. Daily backups are kept for two weeks, weekly ones for eight more, then monthly ones for a year. The backup folder is on the same machine, so copy it somewhere else as well. Copy the whole folder: covers are kept beside the zip files, in `covers`, so they aren't stored again every day.

The app and the web page warn you if the last backup failed or is more than two days old.

To restore one:

```sh
docker compose stop
docker compose run --rm library python -m app.backup restore library-2026-12-28_010000.zip
docker compose start
```

The catalog you had before is kept beside it in the data folder. Sign-ins and API keys are not in these backups, so on a new machine you create them again.

To make one right away: `docker compose exec library python -m app.backup now`

## Problem log

Off unless you turn it on. Set `PROBLEM_LOG=on` in `.env` and the app quietly notes errors, lost connections and what the card camera read, including the cards you corrected. It sends them to your server when it can. No pictures are kept, nothing goes anywhere else, it isn't in the backups, and it is deleted after 30 days. To read it, with repeats grouped and the most urgent first:

```sh
docker compose exec library python -m app.problems
```

Under `volumes` it also says, log or no log, which lists of newer volumes another source couldn't confirm. Looked at one and it is right? `python -m app.problems handled <key>` keeps it away until something about it changes.

## Updating

Update the server first, then the app. Each [release](https://github.com/testyfishy/personal-library/releases) says what changed.

```sh
git pull && docker compose up -d --build
```
