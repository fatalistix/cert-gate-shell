# cert-gate-shell
Cert gate shell

## Usage

Run the script from any POSIX-compatible shell:

```sh
./cert-gate.sh
```

By default it calls `http://127.0.0.1:8080`. To save a different API URL:

```sh
./cert-gate.sh --set-api-url http://host:port
```

The saved config is written to:

```text
${XDG_CONFIG_HOME:-$HOME/.config}/cert-gate/config
```

For a one-time run without changing the saved config:

```sh
./cert-gate.sh --api-url http://host:port
```

You can still override the URL with an environment variable:

```sh
CERT_GATE_API_URL=http://host:port ./cert-gate.sh
```

URL precedence is:

```text
--api-url > --set-api-url > CERT_GATE_API_URL > config file > http://127.0.0.1:8080
```

The script asks for an SSH public key file or a directory containing `*.pub`
keys. It lists available certificate authorities from
`/api/v1/ssh/certificate-authorities`, posts the selected CA and public key to
`/api/v1/ssh/user-certificates`, and writes the returned certificate next to the
public key using OpenSSH naming, for example `id_ed25519-cert.pub`.
