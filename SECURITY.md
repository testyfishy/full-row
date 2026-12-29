# Security

Please report a security problem privately: on the repository's Security tab, choose "Report a vulnerability". Do not open a public issue for it.

The server expects to sit behind a private network such as Tailscale, or an HTTPS reverse proxy. Do not open the port to the internet. `API_TOKEN` in `.env` is the recovery key: whoever has it can reset the password, so make it long and random.

What the server does to stay safe:

- Every address under `/api` needs a signed-in device, except the health check and signing in itself. That is checked before the request is read, and large requests are refused.
- Passwords are stored only as salted scrypt hashes, and sessions only as SHA-256 fingerprints, in a file that the library's own backups leave out.
- A new device needs the password and a matching number picked on a signed-in device. Five wrong passwords stop new sign-ins for 15 minutes.
- Pictures are only fetched over HTTPS from public addresses, with a limit on their size.
- Your own API keys stay on the server. The phone and the web page only ever see the last characters.
- The web page can run only its own script and can't be shown inside another site.
