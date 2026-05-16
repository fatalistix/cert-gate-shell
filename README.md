# cert-gate-shell
Cert gate shell

## Usage

Run the script from any POSIX-compatible shell:

```sh
./cert-gate.sh
```

By default it calls `http://127.0.0.1:8080`. Override that with:

```sh
CERT_GATE_API_URL=http://host:port ./cert-gate.sh
```

The script asks for an SSH public key file or a directory containing `*.pub`
keys. It lists available certificate authorities from
`/api/v1/ssh/certificate-authorities`, posts the selected CA and public key to
`/api/v1/ssh/user-certificates`, and writes the returned certificate next to the
public key using OpenSSH naming, for example `id_ed25519-cert.pub`.
