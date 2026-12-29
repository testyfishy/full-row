# Security

Please report a security problem privately: on the repository's Security tab, choose "Report a vulnerability". Do not open a public issue for it.

The server expects to sit behind a private network such as Tailscale, or an HTTPS reverse proxy. It has one access key for everyone who uses it. Use a long random one, and do not open the port to the internet.

What the server does to stay safe:

- Every address under `/api` needs the key, except the health check. The key is checked before the request is read, and large requests are refused.
- Pictures are only fetched over HTTPS from public addresses, with a limit on their size.
- Your own API keys stay on the server. The phone and the web page only ever see the last characters.
- The web page can run only its own script and can't be shown inside another site.
