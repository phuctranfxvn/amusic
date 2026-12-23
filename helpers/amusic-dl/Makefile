VERSION ?= $(shell cat ../../VERSION 2>/dev/null || echo dev)
LDFLAGS := -s -w -X main.Version=$(VERSION)
OUT     ?= bin

.PHONY: build universal test vet clean

build:
	rm -f $(OUT)/amusic-dl
	go build -trimpath -ldflags "$(LDFLAGS)" -o $(OUT)/amusic-dl ./cmd/amusic-dl

# Universal (arm64 + x86_64) binary for bundling into amusic.app.
universal:
	rm -f $(OUT)/amusic-dl
	GOOS=darwin GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -ldflags "$(LDFLAGS)" -o $(OUT)/amusic-dl-arm64 ./cmd/amusic-dl
	GOOS=darwin GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags "$(LDFLAGS)" -o $(OUT)/amusic-dl-amd64 ./cmd/amusic-dl
	lipo -create -output $(OUT)/amusic-dl $(OUT)/amusic-dl-arm64 $(OUT)/amusic-dl-amd64
	rm $(OUT)/amusic-dl-arm64 $(OUT)/amusic-dl-amd64
	lipo -info $(OUT)/amusic-dl

test:
	go test -race ./...

vet:
	go vet ./...
	test -z "$$(gofmt -l .)"

clean:
	rm -rf $(OUT)
