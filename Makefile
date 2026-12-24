.PHONY: app test-native

app:
	bash native/build.sh

test-native: app
	.native-build/Nekomaci.app/Contents/MacOS/Nekomaci --smoke-test
