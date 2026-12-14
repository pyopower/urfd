# urfd-reflector (Docker)

Multi-architecture image (amd64, arm64, armv7) with a complete **urfd** multimode reflector and its
**tcd** transcoder, all modes by software (mbelib-neo + Codec2), no AMBE dongle needed.

```
docker pull ghcr.io/pyopower/urfd-reflector:latest
```

1. Copy `docker-compose.yml` and edit the variables.
2. For every mode you set to `false`, comment out its port under `ports:` as well.
3. `docker compose up -d`
4. Dashboard at `http://your-server:8188`.

The image is rebuilt by GitHub Actions (`.github/workflows/docker.yml`) on every push to the
`protocol-enable` branch, from the commit that was pushed. Every variable is documented in Spanish at
https://gitlab.com/C31AG/urfd-reflector.

YSF module by DG-ID is on by default (`YSF_DGID=true`): DG-ID 10 -> module A, 11 -> B, 12 -> C...,
only for modules listed in `MODULES`; DG-ID 0-9 keep the current module.

Build it yourself, from the repository root:

```
docker buildx build --platform linux/amd64,linux/arm64,linux/arm/v7 -t urfd-reflector docker/
```
