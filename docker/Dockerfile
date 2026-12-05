# Hardened GoQuorum image: rebuilds the v24.4.1 release with a patched Go
# toolchain and patched modules, on an up-to-date Alpine base.
ARG GO_IMAGE=golang:1.27-alpine
ARG RUNTIME_IMAGE=alpine:3.22

FROM ${GO_IMAGE} AS build
ARG QUORUM_REPO=https://github.com/Consensys/quorum.git
ARG QUORUM_REF=v24.4.1
ARG QUORUM_COMMIT=8585ac91f198ad53977b5293a9dfdf366779b556

RUN apk add --no-cache git gcc musl-dev linux-headers

WORKDIR /src
RUN git clone --depth 1 --branch "${QUORUM_REF}" "${QUORUM_REPO}" . \
    && test "$(git rev-parse HEAD)" = "${QUORUM_COMMIT}"

# Minimum versions that clear the known advisories (shared with install_quorum.sh).
# -checklinkname=0 is required by the old fjl/memsize dependency on Go >= 1.23.
COPY patched-modules.txt /tmp/patched-modules.txt
RUN xargs go get < /tmp/patched-modules.txt \
    && go build -trimpath -ldflags "-s -w -checklinkname=0" -o /out/ ./cmd/geth ./cmd/bootnode

FROM ${RUNTIME_IMAGE}
RUN apk upgrade --no-cache \
    && addgroup -S -g 10001 quorum \
    && adduser -S -D -H -u 10001 -G quorum quorum \
    && mkdir /qdata \
    && chown quorum:quorum /qdata
COPY --from=build /out/geth /out/bootnode /usr/local/bin/
USER quorum
ENTRYPOINT ["geth"]
