FROM golang:1.24.9-alpine AS build

ARG MINIO_RELEASE=RELEASE.2025-10-15T17-29-55Z
ARG MINIO_COMMIT=9e49d5e7a648f00e26f2246f4dc28e6b07f8c84a
ARG TARGETOS=linux
ARG TARGETARCH=amd64

RUN apk add --no-cache ca-certificates curl

WORKDIR /src
RUN curl -fsSL "https://github.com/minio/minio/archive/${MINIO_COMMIT}.tar.gz" \
    | tar -xz --strip-components=1

RUN CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} \
    go build -trimpath -tags kqueue \
      -ldflags "-s -w \
        -X github.com/minio/minio/cmd.Version=${MINIO_RELEASE} \
        -X github.com/minio/minio/cmd.ReleaseTag=${MINIO_RELEASE} \
        -X github.com/minio/minio/cmd.CommitID=${MINIO_COMMIT} \
        -X github.com/minio/minio/cmd.ShortCommitID=${MINIO_COMMIT}" \
      -o /out/minio .

FROM alpine:3.22

LABEL org.opencontainers.image.title="wellness-shop-minio" \
      org.opencontainers.image.source="https://github.com/minio/minio" \
      org.opencontainers.image.version="${MINIO_RELEASE}" \
      org.opencontainers.image.licenses="AGPL-3.0-only"

RUN apk add --no-cache ca-certificates tzdata \
    && addgroup -S -g 1000 minio \
    && adduser -S -D -H -u 1000 -G minio -s /sbin/nologin -h /tmp minio \
    && mkdir -p /data \
    && chown minio:minio /data

COPY --from=build /out/minio /usr/local/bin/minio
COPY --from=build /src/LICENSE /licenses/LICENSE
COPY --from=build /src/CREDITS /licenses/CREDITS

USER 1000:1000

ENV HOME=/tmp

EXPOSE 9000

VOLUME ["/data"]

ENTRYPOINT ["minio"]
CMD ["server", "/data", "--address", ":9000", "--console-address", ":9001"]
