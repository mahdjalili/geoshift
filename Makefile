APP_NAME = GeoShift
APP = build/$(APP_NAME).app
BIN = $(APP)/Contents/MacOS/$(APP_NAME)
SRC = Sources/Schedule.swift Sources/ZoneCatalog.swift Sources/Solar.swift Sources/Location.swift Sources/Window.swift Sources/App.swift
PRIVILEGE = build/Privilege.o

# The version comes from the latest v* tag. Without tags, Info.plist keeps its own version.
VERSION ?= $(patsubst v%,%,$(shell git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null))
BUILD_NUMBER = $(shell echo '$(VERSION)' | awk -F. '{ print $$1 * 10000 + $$2 * 100 + $$3 }')

.PHONY: all test dist run status clean

all: $(APP)

$(APP): $(SRC) Sources/Privilege.c Sources/Privilege.h Sources/system_location.py Info.plist
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	clang -c Sources/Privilege.c -o $(PRIVILEGE)
	swiftc -O -import-objc-header Sources/Privilege.h -framework AppKit -framework ServiceManagement -framework Security -o $(BIN) $(SRC) $(PRIVILEGE)
	cp Info.plist $(APP)/Contents/Info.plist
	$(if $(VERSION),plutil -replace CFBundleShortVersionString -string '$(VERSION)' $(APP)/Contents/Info.plist)
	$(if $(VERSION),plutil -replace CFBundleVersion -string '$(BUILD_NUMBER)' $(APP)/Contents/Info.plist)
	cp Sources/system_location.py $(APP)/Contents/Resources/system_location.py
	codesign --force --sign - $(APP)
	codesign --verify --strict $(APP)

test:
	mkdir -p build
	swiftc -o build/schedule-tests Sources/Schedule.swift Sources/ZoneCatalog.swift Sources/Solar.swift Tests/ScheduleTests.swift
	build/schedule-tests

dist: all
	mkdir -p build/dist
	version=$$(plutil -extract CFBundleShortVersionString raw $(APP)/Contents/Info.plist) && \
	cd build/dist && zip=$(APP_NAME)-$$version-macOS27-arm64.zip && \
	ditto -c -k --keepParent ../$(APP_NAME).app $$zip && \
	shasum -a 256 $$zip > $$zip.sha256

status: all
	$(BIN) --status

run: all
	open $(APP)

clean:
	rm -rf build
