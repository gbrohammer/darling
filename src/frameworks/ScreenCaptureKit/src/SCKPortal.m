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

#import "SCKPortal.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <dbus/dbus.h>
#include <unistd.h>
#import "DarlingSessionBusAddress.h"

#define PORTAL_NAME "org.freedesktop.portal.Desktop"
#define PORTAL_PATH "/org/freedesktop/portal/desktop"
#define SCREENCAST_INTERFACE "org.freedesktop.portal.ScreenCast"
#define REQUEST_INTERFACE "org.freedesktop.portal.Request"
#define SESSION_INTERFACE "org.freedesktop.portal.Session"
#define REQUEST_PATH_PREFIX "/org/freedesktop/portal/desktop/request/"
#define CALL_TIMEOUT_MS 25000
// How long the user may take in the dialog; a portal that never answers must not hang the stream forever.
#define DIALOG_TIMEOUT_S 600

// The portal's Response codes.
enum { ResponseSuccess = 0, ResponseCancelled = 1 };
// Its cursor modes: hidden, embedded in the frames, or sent as metadata.
enum { CursorHidden = 1, CursorEmbedded = 2 };

NSError *SCKError(NSInteger code, NSString *description)
{
	return [NSError errorWithDomain: SCStreamErrorDomain code: code
	                       userInfo: @{ NSLocalizedDescriptionKey: description }];
}

@implementation SCKPortalStream
@synthesize nodeID = _nodeID, sourceType = _sourceType, frame = _frame;

- (instancetype) initWithNode: (uint32_t) node properties: (NSDictionary *) properties
{
	if (!(self = [super init]))
		return nil;
	_nodeID = node;
	_sourceType = [properties[@"source_type"] unsignedIntValue];
	NSArray *position = properties[@"position"], *size = properties[@"size"];
	_frame = CGRectZero;
	if ([size isKindOfClass: [NSArray class]] && size.count == 2) {
		_frame.size = CGSizeMake([size[0] doubleValue], [size[1] doubleValue]);
		if ([position isKindOfClass: [NSArray class]] && position.count == 2)
			_frame.origin = CGPointMake([position[0] doubleValue], [position[1] doubleValue]);
	}
	return self;
}

- (NSString *) description
{
	return [NSString stringWithFormat: @"<SCKPortalStream node %u type %u frame {%g,%g %gx%g}>", _nodeID, _sourceType,
	                                   _frame.origin.x, _frame.origin.y, _frame.size.width, _frame.size.height];
}
@end

#pragma mark - Reading the portal's values

static id readValue(DBusMessageIter *iterator);

static NSDictionary *readDictionary(DBusMessageIter *array)
{
	NSMutableDictionary *result = [NSMutableDictionary dictionary];
	DBusMessageIter entries;
	dbus_message_iter_recurse(array, &entries);
	while (dbus_message_iter_get_arg_type(&entries) == DBUS_TYPE_DICT_ENTRY) {
		DBusMessageIter entry;
		dbus_message_iter_recurse(&entries, &entry);
		const char *key = NULL;
		if (dbus_message_iter_get_arg_type(&entry) == DBUS_TYPE_STRING) {
			dbus_message_iter_get_basic(&entry, &key);
			dbus_message_iter_next(&entry);
			id value = readValue(&entry);
			if (key != NULL && value != nil)
				result[@(key)] = value;
		}
		dbus_message_iter_next(&entries);
	}
	return result;
}

// A value as Foundation objects: strings and object paths as NSString, numbers as NSNumber, structs and arrays
// as NSArray, dictionaries as NSDictionary. Other types (file descriptors among them) are left out.
static id readValue(DBusMessageIter *iterator)
{
	DBusMessageIter inner;
	switch (dbus_message_iter_get_arg_type(iterator)) {
	case DBUS_TYPE_VARIANT:
		dbus_message_iter_recurse(iterator, &inner);
		return readValue(&inner);
	case DBUS_TYPE_STRING:
	case DBUS_TYPE_OBJECT_PATH: {
		const char *string = NULL;
		dbus_message_iter_get_basic(iterator, &string);
		return string ? @(string) : nil;
	}
	case DBUS_TYPE_BOOLEAN: {
		dbus_bool_t value = FALSE;
		dbus_message_iter_get_basic(iterator, &value);
		return @(value != FALSE);
	}
	case DBUS_TYPE_UINT32: {
		dbus_uint32_t value = 0;
		dbus_message_iter_get_basic(iterator, &value);
		return @(value);
	}
	case DBUS_TYPE_INT32: {
		dbus_int32_t value = 0;
		dbus_message_iter_get_basic(iterator, &value);
		return @(value);
	}
	case DBUS_TYPE_UINT64: {
		dbus_uint64_t value = 0;
		dbus_message_iter_get_basic(iterator, &value);
		return @(value);
	}
	case DBUS_TYPE_INT64: {
		dbus_int64_t value = 0;
		dbus_message_iter_get_basic(iterator, &value);
		return @(value);
	}
	case DBUS_TYPE_STRUCT: {
		NSMutableArray *members = [NSMutableArray array];
		dbus_message_iter_recurse(iterator, &inner);
		while (dbus_message_iter_get_arg_type(&inner) != DBUS_TYPE_INVALID) {
			id value = readValue(&inner);
			[members addObject: value ?: [NSNull null]];
			dbus_message_iter_next(&inner);
		}
		return members;
	}
	case DBUS_TYPE_ARRAY: {
		if (dbus_message_iter_get_element_type(iterator) == DBUS_TYPE_DICT_ENTRY)
			return readDictionary(iterator);
		NSMutableArray *elements = [NSMutableArray array];
		dbus_message_iter_recurse(iterator, &inner);
		while (dbus_message_iter_get_arg_type(&inner) != DBUS_TYPE_INVALID) {
			id value = readValue(&inner);
			if (value != nil)
				[elements addObject: value];
			dbus_message_iter_next(&inner);
		}
		return elements;
	}
	default:
		return nil;
	}
}

#pragma mark - Writing options

static void appendStringOption(DBusMessageIter *dictionary, const char *key, const char *value)
{
	DBusMessageIter entry, variant;
	dbus_message_iter_open_container(dictionary, DBUS_TYPE_DICT_ENTRY, NULL, &entry);
	dbus_message_iter_append_basic(&entry, DBUS_TYPE_STRING, &key);
	dbus_message_iter_open_container(&entry, DBUS_TYPE_VARIANT, "s", &variant);
	dbus_message_iter_append_basic(&variant, DBUS_TYPE_STRING, &value);
	dbus_message_iter_close_container(&entry, &variant);
	dbus_message_iter_close_container(dictionary, &entry);
}

static void appendUInt32Option(DBusMessageIter *dictionary, const char *key, dbus_uint32_t value)
{
	DBusMessageIter entry, variant;
	dbus_message_iter_open_container(dictionary, DBUS_TYPE_DICT_ENTRY, NULL, &entry);
	dbus_message_iter_append_basic(&entry, DBUS_TYPE_STRING, &key);
	dbus_message_iter_open_container(&entry, DBUS_TYPE_VARIANT, "u", &variant);
	dbus_message_iter_append_basic(&variant, DBUS_TYPE_UINT32, &value);
	dbus_message_iter_close_container(&entry, &variant);
	dbus_message_iter_close_container(dictionary, &entry);
}

static void appendBooleanOption(DBusMessageIter *dictionary, const char *key, BOOL value)
{
	DBusMessageIter entry, variant;
	dbus_bool_t flag = value ? TRUE : FALSE;
	dbus_message_iter_open_container(dictionary, DBUS_TYPE_DICT_ENTRY, NULL, &entry);
	dbus_message_iter_append_basic(&entry, DBUS_TYPE_STRING, &key);
	dbus_message_iter_open_container(&entry, DBUS_TYPE_VARIANT, "b", &variant);
	dbus_message_iter_append_basic(&variant, DBUS_TYPE_BOOLEAN, &flag);
	dbus_message_iter_close_container(&entry, &variant);
	dbus_message_iter_close_container(dictionary, &entry);
}

#pragma mark - The remembered selection

// Where the restore token of an application's remembered selection of all displays is kept: a file per bundle
// identifier (the process name without one) under the user's Library. The portal hands out a new token with each
// session it restores, and a token works once (xdg-desktop-portal ScreenCast, persist_mode), so the newest one
// replaces the last.
static NSString *restoreTokenPath(void)
{
	NSString *owner = [[NSBundle mainBundle] bundleIdentifier] ?: [[NSProcessInfo processInfo] processName];
	owner = [owner stringByReplacingOccurrencesOfString: @"/" withString: @"_"];
	NSString *directory = [NSHomeDirectory() stringByAppendingPathComponent: @"Library/Application Support/Darling/ScreenCaptureKit"];
	return [directory stringByAppendingPathComponent: [owner stringByAppendingString: @".restore-token"]];
}

static NSString *loadRestoreToken(void)
{
	NSString *token = [NSString stringWithContentsOfFile: restoreTokenPath() encoding: NSUTF8StringEncoding error: NULL];
	token = [token stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
	return token.length ? token : nil;
}

static void saveRestoreToken(NSString *token)
{
	NSString *path = restoreTokenPath();
	if (token.length == 0) {
		[[NSFileManager defaultManager] removeItemAtPath: path error: NULL];
		return;
	}
	[[NSFileManager defaultManager] createDirectoryAtPath: [path stringByDeletingLastPathComponent]
	                          withIntermediateDirectories: YES attributes: @{ NSFilePosixPermissions: @0700 } error: NULL];
	if (![token writeToFile: path atomically: YES encoding: NSUTF8StringEncoding error: NULL])
		NSLog(@"ScreenCaptureKit: cannot keep the screen cast portal's restore token in %@", path);
}

#pragma mark - The session

@implementation SCKPortalSession {
	DBusConnection *_connection;
	NSString *_portalOwner;   // the portal's unique name: Responses from anyone else are ignored
	NSString *_sessionPath;
	NSString *_senderPath;    // this connection's unique name as the portal puts it in request paths
	NSArray<SCKPortalStream *> *_streams;
	unsigned _requests;
}
@synthesize streams = _streams;

// A private connection, so the application's own use of the session bus is not affected.
static DBusConnection *openConnection(void)
{
	NSString *address = DarlingPortalSessionBusAddress();
	if (address == nil)
		return NULL;
	DBusError error;
	dbus_error_init(&error);
	DBusConnection *connection = dbus_connection_open_private([address UTF8String], &error);
	if (connection != NULL && !dbus_bus_register(connection, &error)) {
		dbus_connection_close(connection);
		dbus_connection_unref(connection);
		connection = NULL;
	}
	if (connection != NULL)
		dbus_connection_set_exit_on_disconnect(connection, FALSE);
	dbus_error_free(&error);
	return connection;
}

- (BOOL) connect
{
	_connection = openConnection();
	if (_connection == NULL)
		return NO;
	const char *unique = dbus_bus_get_unique_name(_connection);
	if (unique == NULL || unique[0] != ':')
		return NO;
	_senderPath = [[[NSString stringWithUTF8String: unique + 1] stringByReplacingOccurrencesOfString: @"."
	                                                                                      withString: @"_"] retain];
	return YES;
}

// A property of the ScreenCast interface (AvailableSourceTypes, AvailableCursorModes, version), or nil.
- (id) property: (const char *) name
{
	DBusMessage *call = dbus_message_new_method_call(PORTAL_NAME, PORTAL_PATH, "org.freedesktop.DBus.Properties", "Get");
	if (call == NULL)
		return nil;
	const char *interface = SCREENCAST_INTERFACE;
	dbus_message_append_args(call, DBUS_TYPE_STRING, &interface, DBUS_TYPE_STRING, &name, DBUS_TYPE_INVALID);
	DBusError error;
	dbus_error_init(&error);
	DBusMessage *reply = dbus_connection_send_with_reply_and_block(_connection, call, CALL_TIMEOUT_MS, &error);
	dbus_message_unref(call);
	dbus_error_free(&error);
	id value = nil;
	DBusMessageIter iterator;
	if (reply != NULL && dbus_message_get_type(reply) == DBUS_MESSAGE_TYPE_METHOD_RETURN &&
	    dbus_message_iter_init(reply, &iterator))
		value = readValue(&iterator);
	if (reply != NULL)
		dbus_message_unref(reply);
	return value;
}

// Calls a ScreenCast method that answers with a Request, and waits for its Response. `arguments` appends the
// arguments before the options; `options` adds to them (the handle token is added here). Returns the
// Response's code (or -1 when there is none) and its results.
- (int) request: (const char *) method
      arguments: (void (^)(DBusMessageIter *)) arguments
        options: (void (^)(DBusMessageIter *)) options
        timeout: (NSTimeInterval) timeout
        results: (NSDictionary **) results
{
	*results = nil;
	// The Response can come before the method's reply, so its path, which follows from the token, is listened
	// to first (the portal's documented request path); an old portal that picks its own path is followed below.
	NSString *token = [NSString stringWithFormat: @"darling_sck_%d_%u", (int) getpid(), ++_requests];
	NSString *requestPath = [NSString stringWithFormat: @REQUEST_PATH_PREFIX "%@/%@", _senderPath, token];
	NSString *rule = [NSString stringWithFormat: @"type='signal',interface='" REQUEST_INTERFACE "',member='Response',path='%@'",
	                                             requestPath];
	dbus_bus_add_match(_connection, [rule UTF8String], NULL);

	DBusMessage *call = dbus_message_new_method_call(PORTAL_NAME, PORTAL_PATH, SCREENCAST_INTERFACE, method);
	if (call == NULL)
		return -1;
	DBusMessageIter iterator, dictionary;
	dbus_message_iter_init_append(call, &iterator);
	if (arguments)
		arguments(&iterator);
	dbus_message_iter_open_container(&iterator, DBUS_TYPE_ARRAY, "{sv}", &dictionary);
	appendStringOption(&dictionary, "handle_token", [token UTF8String]);
	if (options)
		options(&dictionary);
	dbus_message_iter_close_container(&iterator, &dictionary);

	DBusError error;
	dbus_error_init(&error);
	DBusMessage *reply = dbus_connection_send_with_reply_and_block(_connection, call, CALL_TIMEOUT_MS, &error);
	dbus_message_unref(call);
	if (reply == NULL || dbus_message_get_type(reply) != DBUS_MESSAGE_TYPE_METHOD_RETURN) {
		NSLog(@"ScreenCaptureKit: the screen cast portal's %s failed: %s", method,
		      dbus_error_is_set(&error) ? error.message : "no reply");
		dbus_error_free(&error);
		if (reply != NULL)
			dbus_message_unref(reply);
		return -1;
	}
	dbus_error_free(&error);
	if (_portalOwner == nil && dbus_message_get_sender(reply) != NULL)
		_portalOwner = [[NSString alloc] initWithUTF8String: dbus_message_get_sender(reply)];
	const char *path = NULL;
	if (dbus_message_iter_init(reply, &iterator) && dbus_message_iter_get_arg_type(&iterator) == DBUS_TYPE_OBJECT_PATH)
		dbus_message_iter_get_basic(&iterator, &path);
	if (path != NULL && ![requestPath isEqualToString: @(path)]) {
		requestPath = @(path);
		rule = [NSString stringWithFormat: @"type='signal',interface='" REQUEST_INTERFACE "',member='Response',path='%@'",
		                                   requestPath];
		dbus_bus_add_match(_connection, [rule UTF8String], NULL);
	}
	dbus_message_unref(reply);

	NSDate *limit = [NSDate dateWithTimeIntervalSinceNow: timeout];
	while ([limit timeIntervalSinceNow] > 0) {
		if (!dbus_connection_read_write(_connection, 250))
			return -1; // disconnected
		DBusMessage *message;
		while ((message = dbus_connection_pop_message(_connection)) != NULL) {
			BOOL ours = dbus_message_is_signal(message, REQUEST_INTERFACE, "Response") &&
			            dbus_message_get_path(message) != NULL && [requestPath isEqualToString: @(dbus_message_get_path(message))] &&
			            dbus_message_get_sender(message) != NULL && [_portalOwner isEqualToString: @(dbus_message_get_sender(message))];
			if (ours) {
				dbus_uint32_t code = 2;
				if (dbus_message_iter_init(message, &iterator) && dbus_message_iter_get_arg_type(&iterator) == DBUS_TYPE_UINT32) {
					dbus_message_iter_get_basic(&iterator, &code);
					dbus_message_iter_next(&iterator);
					id value = readValue(&iterator);
					*results = [value isKindOfClass: [NSDictionary class]] ? value : @{};
				}
				dbus_message_unref(message);
				return (int) code;
			}
			dbus_message_unref(message);
		}
	}
	NSLog(@"ScreenCaptureKit: the screen cast portal did not answer %s in time", method);
	return -1;
}

+ (instancetype) startWithSourceTypes: (uint32_t) types cursorEmbedded: (BOOL) cursor error: (NSError **) error
{
	SCKPortalSession *session = [[[self alloc] init] autorelease];
	NSError *failure = [session startWithSourceTypes: types cursorEmbedded: cursor remembered: NO];
	if (failure != nil) {
		[session close];
		if (error)
			*error = failure;
		return nil;
	}
	return session;
}

+ (instancetype) startRememberedDisplaysWithCursorEmbedded: (BOOL) cursor error: (NSError **) error
{
	SCKPortalSession *session = [[[self alloc] init] autorelease];
	NSError *failure = [session startWithSourceTypes: SCKPortalSourceMonitor cursorEmbedded: cursor remembered: YES];
	if (failure != nil) {
		[session close];
		if (error)
			*error = failure;
		return nil;
	}
	return session;
}

- (NSError *) startWithSourceTypes: (uint32_t) types cursorEmbedded: (BOOL) cursor remembered: (BOOL) remembered
{
	NSError *unavailable = SCKError(SCStreamErrorFailedToStart, @"The desktop's screen cast portal is not available");
	if (![self connect])
		return unavailable;

	// The source types and cursor modes the desktop offers; asking for others fails SelectSources.
	uint32_t availableTypes = [[self property: "AvailableSourceTypes"] unsignedIntValue];
	uint32_t cursorModes = [[self property: "AvailableCursorModes"] unsignedIntValue];
	if (availableTypes == 0) {
		NSLog(@"ScreenCaptureKit: the desktop has no screen cast portal");
		return unavailable;
	}
	if ((types & availableTypes) != 0)
		types &= availableTypes;
	else
		types = availableTypes;

	NSDictionary *results = nil;
	NSString *sessionToken = [NSString stringWithFormat: @"darling_sck_session_%d_%u", (int) getpid(), _requests];
	int code = [self request: "CreateSession" arguments: nil options: ^(DBusMessageIter *options) {
		appendStringOption(options, "session_handle_token", [sessionToken UTF8String]);
	} timeout: 30 results: &results];
	NSString *sessionPath = results[@"session_handle"];
	if (code != ResponseSuccess || ![sessionPath isKindOfClass: [NSString class]])
		return unavailable;
	_sessionPath = [sessionPath copy];

	const char *session = [_sessionPath UTF8String];
	void (^sessionArgument)(DBusMessageIter *) = ^(DBusMessageIter *arguments) {
		dbus_message_iter_append_basic(arguments, DBUS_TYPE_OBJECT_PATH, &session);
	};
	uint32_t cursorMode = cursor ? CursorEmbedded : CursorHidden;
	// persist_mode and restore_token came with version 4 of the interface
	uint32_t version = [[self property: "version"] unsignedIntValue];
	NSString *restoreToken = remembered ? loadRestoreToken() : nil;
	code = [self request: "SelectSources" arguments: sessionArgument options: ^(DBusMessageIter *options) {
		appendUInt32Option(options, "types", types);
		appendBooleanOption(options, "multiple", remembered);
		if (cursorModes & cursorMode)
			appendUInt32Option(options, "cursor_mode", cursorMode);
		if (remembered && version >= 4) {
			// persist until the user revokes it: the desktop asks once, then restores the selection silently
			appendUInt32Option(options, "persist_mode", 2);
			if (restoreToken != nil)
				appendStringOption(options, "restore_token", [restoreToken UTF8String]);
		}
	} timeout: 30 results: &results];
	if (code != ResponseSuccess)
		return code == ResponseCancelled ? [self declined] : unavailable;

	// The dialog: the user picks a screen or a window, or cancels.
	code = [self request: "Start" arguments: ^(DBusMessageIter *arguments) {
		const char *parent = "";
		dbus_message_iter_append_basic(arguments, DBUS_TYPE_OBJECT_PATH, &session);
		dbus_message_iter_append_basic(arguments, DBUS_TYPE_STRING, &parent);
	} options: nil timeout: DIALOG_TIMEOUT_S results: &results];
	if (code == ResponseCancelled)
		return [self declined];
	if (code != ResponseSuccess)
		return unavailable;

	if (remembered && version >= 4) {
		NSString *token = results[@"restore_token"];
		saveRestoreToken([token isKindOfClass: [NSString class]] ? token : nil);
	}

	NSMutableArray *streams = [NSMutableArray array];
	for (NSArray *entry in results[@"streams"]) {
		if ([entry isKindOfClass: [NSArray class]] && entry.count == 2 && [entry[1] isKindOfClass: [NSDictionary class]]) {
			NSLog(@"ScreenCaptureKit: the desktop shares node %@: %@", entry[0],
			      [[entry[1] description] stringByReplacingOccurrencesOfString: @"\n" withString: @" "]);
			[streams addObject: [[[SCKPortalStream alloc] initWithNode: [entry[0] unsignedIntValue] properties: entry[1]] autorelease]];
		}
	}
	if (streams.count == 0) {
		NSLog(@"ScreenCaptureKit: the screen cast portal started without a stream");
		return unavailable;
	}
	_streams = [streams copy];
	return nil;
}

// What macOS answers an application the user did not let record the screen (observed on macOS 27.2.1).
- (NSError *) declined
{
	return SCKError(SCStreamErrorUserDeclined, @"The user declined TCCs for application, window, display capture");
}

- (int) copyPipeWireDescriptor
{
	if (_connection == NULL || _sessionPath == nil)
		return -1;
	DBusMessage *call = dbus_message_new_method_call(PORTAL_NAME, PORTAL_PATH, SCREENCAST_INTERFACE, "OpenPipeWireRemote");
	if (call == NULL)
		return -1;
	const char *session = [_sessionPath UTF8String];
	DBusMessageIter iterator, dictionary;
	dbus_message_iter_init_append(call, &iterator);
	dbus_message_iter_append_basic(&iterator, DBUS_TYPE_OBJECT_PATH, &session);
	dbus_message_iter_open_container(&iterator, DBUS_TYPE_ARRAY, "{sv}", &dictionary);
	dbus_message_iter_close_container(&iterator, &dictionary);
	DBusError error;
	dbus_error_init(&error);
	DBusMessage *reply = dbus_connection_send_with_reply_and_block(_connection, call, CALL_TIMEOUT_MS, &error);
	dbus_message_unref(call);
	int descriptor = -1;
	if (reply != NULL && dbus_message_get_type(reply) == DBUS_MESSAGE_TYPE_METHOD_RETURN &&
	    dbus_message_iter_init(reply, &iterator) && dbus_message_iter_get_arg_type(&iterator) == DBUS_TYPE_UNIX_FD)
		dbus_message_iter_get_basic(&iterator, &descriptor); // libdbus hands out a descriptor of its own
	else
		NSLog(@"ScreenCaptureKit: OpenPipeWireRemote failed: %s", dbus_error_is_set(&error) ? error.message : "no descriptor");
	dbus_error_free(&error);
	if (reply != NULL)
		dbus_message_unref(reply);
	return descriptor;
}

- (void) close
{
	if (_connection != NULL && _sessionPath != nil) {
		DBusMessage *call = dbus_message_new_method_call(PORTAL_NAME, [_sessionPath UTF8String], SESSION_INTERFACE, "Close");
		if (call != NULL) {
			dbus_connection_send(_connection, call, NULL);
			dbus_connection_flush(_connection);
			dbus_message_unref(call);
		}
	}
	[_sessionPath release];
	_sessionPath = nil;
	if (_connection != NULL) {
		dbus_connection_close(_connection);
		dbus_connection_unref(_connection);
		_connection = NULL;
	}
}

- (void) dealloc
{
	[self close];
	[_portalOwner release];
	[_senderPath release];
	[_streams release];
	[super dealloc];
}

@end
