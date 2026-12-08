MACFLAGS = -mmacosx-version-min=14.0
.PHONY: build test test-manager test-manager-macos manager bundle release
build: build/url-handler build/url-handler.dylib

build/.directory:
	mkdir -p build
	touch $@

build/url-handler: main.swift BridgeModels.swift RouteConfiguration.swift Makefile | build/.directory
	xcrun swiftc -module-cache-path build/module-cache -swift-version 5 -target arm64-apple-macosx14.0 $< BridgeModels.swift RouteConfiguration.swift -o build/url-handler-arm64
	xcrun swiftc -module-cache-path build/module-cache -swift-version 5 -target x86_64-apple-macosx14.0 $< BridgeModels.swift RouteConfiguration.swift -o build/url-handler-x86_64
	lipo -create build/url-handler-arm64 build/url-handler-x86_64 -output $@
	codesign --force --sign - --identifier org.notproton-plugin.url-handler $@

build/url-handler.dylib: bootstrap.c | build/.directory
	$(CC) -std=c17 -O2 -Wall -Wextra -Werror $(MACFLAGS) -arch arm64 -arch x86_64 -dynamiclib $< -o $@
	codesign --force --sign - --identifier org.notproton-plugin.url-handler.bootstrap $@

test: build test-manager
	sh test.sh
	sh test-config.sh
	python3 tests/prefix-routing.py
	python3 tests/sessions.py
	python3 tests/bootstrap.py

MANAGER_SOURCES = BridgeModels.swift RouteConfiguration.swift Manager/Models.swift Manager/Discovery.swift Manager/Backend.swift Manager/RouteEditing.swift Manager/ManagerApp.swift

build/url-manager: $(MANAGER_SOURCES) Makefile | build/.directory
	xcrun swiftc -module-cache-path build/manager-cache -swift-version 5 -parse-as-library -Xfrontend -disable-sandbox -target arm64-apple-macosx14.0 $(MANAGER_SOURCES) -o build/url-manager-arm64
	xcrun swiftc -module-cache-path build/manager-cache -swift-version 5 -parse-as-library -Xfrontend -disable-sandbox -target x86_64-apple-macosx14.0 $(MANAGER_SOURCES) -o build/url-manager-x86_64
	lipo -create build/url-manager-arm64 build/url-manager-x86_64 -output $@
	codesign --force --sign - --identifier org.notproton.url-manager $@

manager: build/manager.stamp
build/manager.stamp: build/url-manager build/url-handler build/url-handler.dylib url-handler.conf scripts/package-manager.py
	python3 scripts/package-manager.py
	touch $@

build/test-discovery: BridgeModels.swift Manager/Models.swift Manager/Discovery.swift tests/DiscoveryTests.swift | build/.directory
	xcrun swiftc -module-cache-path build/test-cache -target "$(shell uname -m)-apple-macosx14.0" $^ -o $@

build/test-backend: BridgeModels.swift RouteConfiguration.swift Manager/Models.swift Manager/Backend.swift tests/manager-backend.swift | build/.directory
	xcrun swiftc -module-cache-path build/test-cache -target "$(shell uname -m)-apple-macosx14.0" $^ -o $@

build/test-route-editing: BridgeModels.swift RouteConfiguration.swift Manager/Models.swift Manager/RouteEditing.swift tests/RouteEditingTests.swift | build/.directory
	xcrun swiftc -module-cache-path build/test-cache -target "$(shell uname -m)-apple-macosx14.0" $^ -o $@

test-manager: build/test-discovery build/test-backend build/test-route-editing
	./build/test-discovery
	./build/test-backend
	./build/test-route-editing

build/test-manager-integration: BridgeModels.swift RouteConfiguration.swift Manager/Models.swift Manager/Backend.swift tests/ManagerIntegration.swift | build/.directory
	xcrun swiftc -module-cache-path build/test-cache -target "$(shell uname -m)-apple-macosx14.0" $^ -o $@

test-manager-macos: manager build/test-manager-integration
	./build/test-manager-integration "$(CURDIR)/build/manager-app/NotProton URL Manager.app/Contents/Resources/Payload"

# A standalone installer distribution; stock 1.3.0 has no .npplugin bundle API.
bundle: release
release: build manager
	rm -rf build/release
	mkdir -p build/release/url-handler/build dist
	cp install.sh url-handler.conf README.md routes.example.json build/release/url-handler/
	cp build/url-handler build/url-handler.dylib build/release/url-handler/build/
	rm -f dist/notproton-plugin-url-handler.zip
	cd build/release && /usr/bin/zip -q -r ../../dist/notproton-plugin-url-handler.zip url-handler
	rm -f dist/NotProton-URL-Manager.zip
	cd build/manager-app && /usr/bin/zip -q -r ../../dist/NotProton-URL-Manager.zip "NotProton URL Manager.app"
