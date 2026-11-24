.PHONY: build test bundle
build: build/url-handler

build/url-handler: main.swift
	mkdir -p build
	xcrun swiftc -module-cache-path build/module-cache -swift-version 5 -target "$(shell uname -m)-apple-macosx14.0" $< -o $@

test: build
	sh test.sh
	sh test-config.sh


bundle: build
	mkdir -p "build/URL Handler.npplugin"
	install -m 755 build/url-handler "build/URL Handler.npplugin/url-handler"
	install -m 644 url-handler.conf "build/URL Handler.npplugin/40-url-handler.conf"
