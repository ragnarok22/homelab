# Private Business origins

Keep prepared origin files in ignored `config/nginx/` or at explicitly overridden private host paths. Each service mounts its own `tls/` directory containing only the origin leaf/key and the public CA certificate; the CA signing key is not a runtime dependency. NPM stores its own scoped client key and CA, not the origin private key.

For DocuSeal and n8n, render `origins/http.conf.template` to a private `default.conf`. Supply non-secret validated values for `ORIGIN_SERVER_NAME`, `HOME_NPM_IP`, `ORIGIN_GENERATION`, `APP_UPSTREAM` and a temporary secret `ORIGIN_GATE_TOKEN` from outside Git. Substitute **only** those variables so nginx variables such as `$http_upgrade` are not expanded by the operator shell. For n8n, send forwarded host/proto and WebSocket headers through both proxies and configure two trusted hops. For Invoice Ninja use the service-specific template, its restored `public`/`storage` mounts and FastCGI, not HTTP to PHP-FPM.

Run `nginx -t` before reload. Do not mount an unrendered template as the live configuration. While gated, do not print the rendered config (`nginx -T` includes the gate token). Store a closed and an approved release version privately. On release remove only the gate condition and replace the generation marker with a new, non-secret value. Verify the new marker on fresh HTTPS connections before accepting traffic.
