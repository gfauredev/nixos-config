#!/bin/sh
# Generate the local root CA (name-constrained to localhost) Caddy signs its certificates with
# Constraints only apply to the types of names they mention: without the IP exclusions, a DNS-only one would let this CA,
# trusted system-wide, sign certificates for any IP address
# Expects CA_DIR, CA_KEY & CA_CERT
mkdir -p "$CA_DIR"
chmod 0700 "$CA_DIR"
tmp_key=$(mktemp "$CA_DIR/root.key.XXXXXX")
tmp_crt=$(mktemp "$CA_DIR/root.crt.XXXXXX")
trap 'rm -f "$tmp_key" "$tmp_crt"' EXIT
no_ip="excluded;IP:0.0.0.0/0.0.0.0,excluded;IP:0:0:0:0:0:0:0:0/0:0:0:0:0:0:0:0"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -keyout "$tmp_key" -out "$tmp_crt" -days 3650 \
  -subj "/CN=Caddy Localhost Root CA" \
  -addext "basicConstraints=critical,CA:TRUE,pathlen:1" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" \
  -addext "nameConstraints=critical,permitted;DNS:localhost,permitted;DNS:.localhost,$no_ip"
chmod 0600 "$tmp_key"
chmod 0644 "$tmp_crt"
mv -f "$tmp_key" "$CA_KEY"
mv -f "$tmp_crt" "$CA_CERT"
# Clear any legacy Caddy-generated intermediate certs so Caddy re-issues under the new root CA
rm -rf /var/lib/caddy/.local/share/caddy/pki/authorities/local
trap - EXIT
