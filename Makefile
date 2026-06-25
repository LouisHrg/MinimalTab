APP_NAME := MinimalTab
CONFIG := release
APP_BUNDLE := .build/$(APP_NAME).app
BINARY := .build/$(CONFIG)/$(APP_NAME)

.PHONY: build app run clean

build:
	swift build -c $(CONFIG)

app: build
	rm -rf "$(APP_BUNDLE)"
	mkdir -p "$(APP_BUNDLE)/Contents/MacOS"
	mkdir -p "$(APP_BUNDLE)/Contents/Resources"
	cp "$(BINARY)" "$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)"
	cp "Resources/Info.plist" "$(APP_BUNDLE)/Contents/Info.plist"
	cp "Resources/AppIcon.icns" "$(APP_BUNDLE)/Contents/Resources/AppIcon.icns"
	@echo "Built $(APP_BUNDLE)"

run: app
	open "$(APP_BUNDLE)"

clean:
	swift package clean
	rm -rf "$(APP_BUNDLE)"
