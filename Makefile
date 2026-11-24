.PHONY: build test
build: build/url-handler

build/url-handler: main.swift
	mkdir -p build
	xcrun swiftc -module-cache-path build/module-cache -swift-version 5 -target "$(shell uname -m)-apple-macosx14.0" $< -o $@

test: build
	sh test.sh
