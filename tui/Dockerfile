# Privacy-Pi TUI Dockerfile
# Multi-stage build for minimal image size

# Build stage
FROM golang:1.24-alpine AS builder

WORKDIR /build

# Install git for go mod download
RUN apk add --no-cache git

# Copy go mod files first for better caching
COPY go.mod go.sum ./
RUN go mod download

# Copy source code
COPY . .

# Build the TUI binary
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-w -s" -o privacy-pi ./cmd/main.go

# Build the test binary
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-w -s" -o privacy-pi-test ./cmd/test/main.go

# Runtime stage
FROM alpine:latest

# Install minimal dependencies for terminal
RUN apk add --no-cache ncurses

WORKDIR /app

# Copy binaries from builder
COPY --from=builder /build/privacy-pi /app/
COPY --from=builder /build/privacy-pi-test /app/

# Default to running the TUI
ENTRYPOINT ["/app/privacy-pi"]
