# <img src="assets/favicon.svg" style="padding-right:8px" title="Apollo logo" alt="finding the hidden treasure" width="32"> Apollo


## Description

`Apollo` is a web-app, that helps with hackathon management.
It's easy to set up as a host and just as intuitive to use as a contestant as well.

## During the hackathon

1. Contestants join the event.
2. They submit their solutions
   - if it's correct, they get their points.
   - if it's incorrect, `apollo` rejects the solution, obviously
3. Everyone can see the standings in real-time.

## Features

- Simplicity.
- State saving: to disk
- Customisability: see [`.env.example`], admin interface at `/admin`
- Intuitive design: eg. session cookies
- Strong security: [see details and common pitfalls to watch out for](#Security).

## Deployment process

1. The host sets up the server
   - for easy, assisted deployment see [linux systemd deployment](#linux-systemd-deployment).
   - otherwise look at [`make help`](./Makefile), [`.env.example`] and [example systemd service] for inspiration
2. Sets the `admin_password` (this will be used for encryption and authentication).
3. Adds puzzles to the apollo event. (using admin page under `/admin`)
   - upload them one by one
   - upload from .csv file, eg: [`secret-puzzles.csv`](./secret-puzzles.csv)
      - **name**: `string`
      - **solution**: `string`
      - **value**: `unsigned int`

And it's ready to take contestants, the hackathon can finally start!

### Linux systemd deployment

#### 1. Get an app bundle

- from a [github release](https://github.com/csboo/apollo/releases/latest) (eg: `apollo-web-x86_64-unknown-linux-musl.tar`) and untar it: `tar -xvf <your-bundle.tar>`
- building locally: eg: `make bundle PROFILE=release` (see `make help` for all options)

now you have a dir that contains:
- the backend binary: `apollo-server`
- the web-ui: `public/`
- the env file: [`apollo-deploy.env`] 
- and the [deploy script]

### 2. Run the [deploy script]
This script creates the service user-account, the systemd service and installs the binary.
It requires Bash; run it as root:

```sh
sudo ./deploy-systemd.sh
```

All deployer settings are in [`apollo-deploy.env`], including install paths, service user-account, restart policy, and Apollo's configs, namely the port, bind address, event title, and state path. The script prints the full configuration and asks for explicit confirmation before making system changes. It generates the systemd unit and runtime environment file from this config on every deployment, so edit this file and redeploy to change settings. The default configuration binds to localhost. Use `-h` or `--help` to show the script usage.

The app's state is stored in `/var/lib/apollo` by default. The installer writes the files but does not call systemd; after success it prints the command to reload systemd and start Apollo. Use `sudo systemctl status apollo` to inspect it, and `sudo journalctl -u apollo -f` to follow its logs. Set the initial admin password through the web-app's admin page after it starts. Configure HTTPS before making the service reachable beyond localhost.

> [!note]
> As a host pay attention to security and make sure to use `https`, as your hackathon contestants might have success cheating otherwise. Also, cookies do **not** work outside of `localhost` without `https`.

> [!tip]
> [`Certbot`] can help you get `https` easily.

> [!note]
> No rate-limiting is implemented, and anyway in general, it's advisable to put `apollo` behind a reverse-proxy, eg: [`nginx`] or [`traefik`].

## Security

- We use [`Argon2`] for password-hashing.
- Puzzle solutions are also stored as [`Argon2`] hashes (not raw plaintext).
- State saving is encrypted with [`chacha20poly1305`] (based on [this great guide])

## About

Development started in 2025 by [@csboo] and [@jarjk], two elder students of the [Lovassy László Gimnázium] to have a nice little manager for the famous in-house, annual hackathon: **Kódfejtő**.
The great logo was designed by [@xou].

## Caveats (i.e. `apollo` is a WIP)

- See [open issues].
- [`dioxus`] is in beta, so be patient during development.

## Code/Contributing

`Apollo` is written using [`dioxus`] (a React-like framework for/in [Rust]), styled with [`tailwindcss`].
To be able to contribute, [Rust] knowledge is most certainly necessary, go ahead and read the [amazing rustbook], afterward familirialise yourself with the [`dioxus` guide].
Also make sure to [open an issue] or reach out to us (somehow), before opening a PR ([here's a guide] for complete rookies) to make sure it aligns with our *unwritten* goals.
Definitely try to read the code and see whether you can understand it, we strive to write readable, easy-to-understand code.

[`apollo-cli.py`] is a manual CLI (mocker) client for testing the backend/server. See `./apollo-cli.py help`.

[`.env.example`]: ./.env.example
[`dioxus`]: https://dioxuslabs.com/
[Rust]: https://rust-lang.org
[`Argon2`]: https://en.wikipedia.org/wiki/Argon2
[`chacha20poly1305`]: https://en.wikipedia.org/wiki/ChaCha20-Poly1305
[this great guide]: https://kerkour.com/rust-file-encryption-chacha20poly1305-argon2
[`Certbot`]: https://certbot.eff.org/
[`nginx`]: https://nginx.org/en/
[`traefik`]: https://doc.traefik.io/traefik/
[deploy script]: ./deploy/deploy-systemd.sh
[`apollo-deploy.env`]: ./deploy/apollo-deploy.env
[example systemd service]: ./apollo-example.service
[@csboo]: https://github.com/csboo
[@jarjk]: https://github.com/jarjk
[@xou]: https://yoursit.ee/xou
[Lovassy László Gimnázium]: https://web.lovassy.hu
[open issues]: https://github.com/csboo/apollo/issues/
[amazing rustbook]: https://doc.rust-lang.org/stable/book/
[open an issue]: https://github.com/csboo/apollo/issues/new/
[here's a guide]: https://docs.github.com/en/get-started/start-your-journey/about-github-and-git
[`dioxus` guide]: https://dioxuslabs.com/learn/0.7/
[`tailwindcss`]: https://tailwindcss.com/
[`apollo-cli.py`]: ./apollo-cli.py
