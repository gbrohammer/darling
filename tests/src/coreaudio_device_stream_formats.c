/*
 This file is part of Darling.

 Copyright (C) 2026 Darling Developers

 Darling is free software: you can redistribute it and/or modify
 it under the terms of the GNU General Public License as published by
 the Free Software Foundation, either version 3 of the License, or
 (at your option) any later version.

 Darling is distributed in the hope that it will be useful,
 but WITHOUT ANY WARRANTY; without even the implied warranty of
 MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 GNU General Public License for more details.

 You should have received a copy of the GNU General Public License
 along with Darling.  If not, see <http://www.gnu.org/licenses/>.
*/

// A device answers its stream's format properties (kAudioStreamPropertyPhysicalFormat and the rest) for the
// first stream it has in the property's scope, and in the global scope; in a scope without a stream they are
// unknown properties. Observed on macOS 27.2.1 with the default output device. Microsoft Teams reads the
// physical format of its speaker this way before it starts call audio. Needs an output device.
// Prints PASS/FAIL lines; the exit code is the number of failures (77 without an output device).

#include <CoreAudio/CoreAudio.h>
#include <stdio.h>
#include <string.h>

static int failures;
#define CHECK(cond, ...) do { if (cond) printf("PASS: "); else { printf("FAIL: "); failures++; } printf(__VA_ARGS__); printf("\n"); } while (0)

static OSStatus format(AudioObjectID object, AudioObjectPropertySelector selector, AudioObjectPropertyScope scope,
	AudioStreamBasicDescription *out)
{
	AudioObjectPropertyAddress address = { selector, scope, kAudioObjectPropertyElementMain };
	UInt32 size = sizeof(*out);
	memset(out, 0, sizeof(*out));
	return AudioObjectGetPropertyData(object, &address, 0, NULL, &size, out);
}

int main(void)
{
	setvbuf(stdout, NULL, _IONBF, 0);
	AudioObjectPropertyAddress defaultOutput = { kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal,
		kAudioObjectPropertyElementMain };
	AudioDeviceID device = 0;
	UInt32 size = sizeof(device);
	if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &defaultOutput, 0, NULL, &size, &device) != noErr || device == 0) {
		printf("SKIP: no output device\n");
		return 77;
	}
	AudioObjectPropertyAddress streamsAddress = { kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput,
		kAudioObjectPropertyElementMain };
	AudioStreamID streams[8];
	size = sizeof(streams);
	CHECK(AudioObjectGetPropertyData(device, &streamsAddress, 0, NULL, &size, streams) == noErr && size >= sizeof(AudioStreamID),
	      "the default output device has an output stream");
	if (size < sizeof(AudioStreamID))
		return failures;

	AudioStreamBasicDescription ofStream, ofDevice;
	const AudioObjectPropertySelector selectors[] = { kAudioStreamPropertyPhysicalFormat, kAudioStreamPropertyVirtualFormat };
	const char *names[] = { "physical format", "virtual format" };
	for (int i = 0; i < 2; i++) {
		CHECK(format(streams[0], selectors[i], kAudioObjectPropertyScopeGlobal, &ofStream) == noErr, "the stream has its %s", names[i]);
		OSStatus status = format(device, selectors[i], kAudioObjectPropertyScopeOutput, &ofDevice);
		CHECK(status == noErr && memcmp(&ofStream, &ofDevice, sizeof(ofStream)) == 0,
		      "the device answers the %s in the output scope with the stream's (%d, %.0f Hz)", names[i], (int) status, ofDevice.mSampleRate);
		status = format(device, selectors[i], kAudioObjectPropertyScopeGlobal, &ofDevice);
		CHECK(status == noErr && memcmp(&ofStream, &ofDevice, sizeof(ofStream)) == 0,
		      "and in the global scope (%d)", (int) status);
		AudioObjectPropertyAddress address = { selectors[i], kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain };
		CHECK(AudioObjectHasProperty(device, &address), "AudioObjectHasProperty says the device has the %s", names[i]);
	}

	AudioObjectPropertyAddress input = { kAudioStreamPropertyPhysicalFormat, kAudioObjectPropertyScopeInput, kAudioObjectPropertyElementMain };
	streamsAddress.mScope = kAudioObjectPropertyScopeInput;
	size = 0;
	AudioObjectGetPropertyDataSize(device, &streamsAddress, 0, NULL, &size);
	if (size == 0) {
		CHECK(format(device, kAudioStreamPropertyPhysicalFormat, kAudioObjectPropertyScopeInput, &ofDevice) == kAudioHardwareUnknownPropertyError
		      && !AudioObjectHasProperty(device, &input),
		      "in the input scope, where the device has no stream, the format is an unknown property");
	}

	AudioObjectPropertyAddress ranged = { kAudioStreamPropertyAvailablePhysicalFormats, kAudioObjectPropertyScopeOutput,
		kAudioObjectPropertyElementMain };
	size = 0;
	CHECK(AudioObjectGetPropertyDataSize(device, &ranged, 0, NULL, &size) == noErr && size >= sizeof(AudioStreamRangedDescription)
	      && size % sizeof(AudioStreamRangedDescription) == 0,
	      "the device lists the stream's available physical formats (%u bytes)", (unsigned) size);

	printf(failures ? "FAILED %d\n" : "ALL PASSED\n", failures);
	return failures;
}
