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

#import "AVCaptureCameraBackend.h"
#if DARLING_HAVE_PIPEWIRE
#import "DarlingPipeWire.h"
#endif
#include <dlfcn.h>
#include <mach/mach_time.h>
#include <math.h>
#include <pthread.h>

NSString *const AVCaptureCameraBackendCamerasChangedNotification = @"AVCaptureCameraBackendCamerasChangedNotification";

#if DARLING_HAVE_PIPEWIRE
const struct darling_pipewire *DarlingPipeWireLoad(void)
{
	static struct darling_pipewire table;
	static const struct darling_pipewire *result;
	static dispatch_once_t once;

	dispatch_once(&once, ^{
		void *lib = dlopen("/usr/lib/native/libpipewire.dylib", RTLD_NOW | RTLD_LOCAL);
		int (*available)(void) = lib ? (int (*)(void)) dlsym(lib, "darling_pipewire_available") : NULL;
		if (available == NULL || !available()) {
			NSLog(@"AVFoundation: the host's libpipewire is not available; there are no cameras");
			return;
		}
#define DARLING_PIPEWIRE_RESOLVE(name, ret, args) \
		table.name = (ret (*) args) dlsym(lib, "pw_" #name); \
		if (table.name == NULL) { NSLog(@"AVFoundation: libpipewire lacks pw_%s; there are no cameras", #name); return; }
		DARLING_PIPEWIRE_FUNCTIONS(DARLING_PIPEWIRE_RESOLVE)
#undef DARLING_PIPEWIRE_RESOLVE
		table.init(NULL, NULL);
		result = &table;
	});
	return result;
}

#endif

#pragma mark - Modes and cameras

@implementation AVCaptureCameraMode
- (double) maxRate {
	double best = 0;
	for (NSNumber *rate in [self allRates])
		best = MAX(best, [rate doubleValue]);
	return best;
}
- (NSArray<NSNumber *> *) allRates {
	NSMutableSet *set = [NSMutableSet setWithArray: _rawRates ?: @[]];
	[set addObjectsFromArray: _mjpgRates ?: @[]];
	return [[set allObjects] sortedArrayUsingComparator: ^NSComparisonResult(NSNumber *a, NSNumber *b) {
		return [b compare: a];
	}];
}
- (void) dealloc {
	[_rawRates release];
	[_mjpgRates release];
	[super dealloc];
}
@end

@implementation AVCaptureCameraInfo
- (void) dealloc {
	[_uniqueID release];
	[_localizedName release];
	[_modelID release];
	[_manufacturer release];
	[_modes release];
	[super dealloc];
}
@end

#if DARLING_HAVE_PIPEWIRE

// A video source node as the registry announced it, with the formats it enumerated.
@interface AVCaptureCameraNode : NSObject {
@public
	uint32_t id;
	uint32_t serial;
	int priority;
	struct pw_node *proxy;
	struct spa_hook listener;
	BOOL complete; // its formats are in
}
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *props;
@property (nonatomic, retain) NSMutableArray<NSDictionary *> *formats; // {width, height, mjpg, rawFormat, rates}
@end
@implementation AVCaptureCameraNode
- (void) dealloc {
	[_props release];
	[_formats release];
	[super dealloc];
}
@end

#pragma mark - Streams

@interface AVCaptureCameraStream () {
@public
	struct pw_stream *stream;
	struct spa_hook listener;
	AVCaptureCameraFrameHandler handler;
	BOOL mjpg;
	uint32_t rawFormat;
	int width, height;
}
@property (nonatomic, assign) AVCaptureCameraBackend *backend;
@end

@interface AVCaptureCameraBackend (Streams)
- (const struct darling_pipewire *) pipeWire;
- (void) runBlockOnLoop: (void (^)(void)) block;
@end

@interface AVCaptureCameraBackend () {
	const struct darling_pipewire *pw;
	struct pw_main_loop *mainLoop;
	struct pw_loop *loop;
	struct pw_context *context;
	struct pw_core *core;
	struct spa_hook coreListener;
	struct pw_registry *registry;
	struct spa_hook registryListener;
	pthread_t loopThreadID;    // the thread that runs the loop
	int pendingSync;           // the sequence of the sync that completes the enumeration in progress
	BOOL enumerated;           // the first enumeration is complete
	NSCondition *condition;
	NSMutableDictionary<NSNumber *, AVCaptureCameraNode *> *nodes; // by node id, loop thread only
	NSArray<AVCaptureCameraInfo *> *cameras;                        // under condition
}
- (void) publishCameras;
@end

// The loop runs blocks handed to it from other threads with pw_loop_invoke().
// The invocation owns the block (a copy) and releases it once it has run, so the block lives as long as it is
// queued, whatever pw_loop_invoke() does about waiting.
static int invokeBlock(struct spa_loop *loop, bool async, uint32_t seq, const void *data, size_t size, void *userData)
{
	void (^block)(void) = (void (^)(void)) userData;
	block();
	[block release];
	return 0;
}

#pragma mark Stream events

static void streamParamChanged(void *data, uint32_t id, const struct spa_pod *param)
{
	AVCaptureCameraStream *self = (AVCaptureCameraStream *) data;
	if (param == NULL || id != SPA_PARAM_Format)
		return;
	uint32_t mediaType, mediaSubtype;
	if (spa_format_parse(param, &mediaType, &mediaSubtype) < 0)
		return;
	if (mediaSubtype == SPA_MEDIA_SUBTYPE_raw) {
		struct spa_video_info_raw raw;
		spa_zero(raw);
		spa_format_video_raw_parse(param, &raw);
		self->mjpg = NO;
		self->rawFormat = raw.format;
		self->width = (int) raw.size.width;
		self->height = (int) raw.size.height;
	} else if (mediaSubtype == SPA_MEDIA_SUBTYPE_mjpg) {
		struct spa_video_info_mjpg mjpg;
		spa_zero(mjpg);
		spa_format_video_mjpg_parse(param, &mjpg);
		self->mjpg = YES;
		self->width = (int) mjpg.size.width;
		self->height = (int) mjpg.size.height;
	} else
		return;

	// The frames are mapped into this process: plain or file-descriptor memory, not DMA buffers.
	uint8_t buffer[256];
	struct spa_pod_builder builder = SPA_POD_BUILDER_INIT(buffer, sizeof(buffer));
	const struct spa_pod *params[1];
	params[0] = spa_pod_builder_add_object(&builder, SPA_TYPE_OBJECT_ParamBuffers, SPA_PARAM_Buffers,
		SPA_PARAM_BUFFERS_dataType, SPA_POD_CHOICE_FLAGS_Int((1 << SPA_DATA_MemPtr) | (1 << SPA_DATA_MemFd)));
	[self.backend pipeWire]->stream_update_params(self->stream, params, 1);
}

static void streamStateChanged(void *data, enum pw_stream_state old, enum pw_stream_state state, const char *error)
{
	if (state == PW_STREAM_STATE_ERROR)
		NSLog(@"AVFoundation: the camera stream failed: %s", error ? error : "unknown error");
}

static void streamProcess(void *data)
{
	AVCaptureCameraStream *self = (AVCaptureCameraStream *) data;
	const struct darling_pipewire *pw = [self.backend pipeWire];
	struct pw_buffer *buffer = pw->stream_dequeue_buffer(self->stream);
	if (buffer == NULL)
		return;
	struct spa_data *d = &buffer->buffer->datas[0];
	if (d->data != NULL && d->chunk != NULL && d->chunk->size > 0 && self->handler != nil) {
		uint32_t offset = MIN(d->chunk->offset, d->maxsize);
		uint32_t size = MIN(d->chunk->size, d->maxsize - offset);
		self->handler((const uint8_t *) d->data + offset, size, d->chunk->stride, self->mjpg, self->rawFormat,
		              self->width, self->height, mach_absolute_time());
	}
	pw->stream_queue_buffer(self->stream, buffer);
}

static const struct pw_stream_events streamEvents = {
	PW_VERSION_STREAM_EVENTS,
	.state_changed = streamStateChanged,
	.param_changed = streamParamChanged,
	.process = streamProcess,
};

@implementation AVCaptureCameraStream
- (void) stop {
	AVCaptureCameraBackend *backend = self.backend;
	if (backend == nil)
		return;
	[backend runBlockOnLoop: ^{
		if (stream != NULL) {
			[backend pipeWire]->stream_disconnect(stream);
			[backend pipeWire]->stream_destroy(stream);
			stream = NULL;
		}
		[handler release];
		handler = nil;
	}];
	self.backend = nil;
}
- (void) dealloc {
	[self stop];
	[super dealloc];
}
@end

#pragma mark Registry events

static NSDictionary *dictionaryFromSpaDict(const struct spa_dict *dict)
{
	NSMutableDictionary *result = [NSMutableDictionary dictionary];
	const struct spa_dict_item *item;
	if (dict == NULL)
		return result;
	spa_dict_for_each(item, dict) {
		if (item->key != NULL && item->value != NULL)
			[result setObject: [NSString stringWithUTF8String: item->value] forKey: [NSString stringWithUTF8String: item->key]];
	}
	return result;
}

// The values of a property of a format as a list (one value, or the choices of an enumeration or a range).
static const void *podValues(const struct spa_pod_prop *prop, uint32_t *count, uint32_t *choice)
{
	const struct spa_pod *values = spa_pod_get_values(&prop->value, count, choice);
	return SPA_POD_BODY_CONST(values);
}

static void nodeParam(void *data, int seq, uint32_t paramID, uint32_t index, uint32_t next, const struct spa_pod *param)
{
	AVCaptureCameraNode *node = (AVCaptureCameraNode *) data;
	uint32_t mediaType, mediaSubtype;
	if (paramID != SPA_PARAM_EnumFormat || spa_format_parse(param, &mediaType, &mediaSubtype) < 0 ||
	    mediaType != SPA_MEDIA_TYPE_video)
		return;
	if (mediaSubtype != SPA_MEDIA_SUBTYPE_raw && mediaSubtype != SPA_MEDIA_SUBTYPE_mjpg)
		return;

	uint32_t rawFormat = 0;
	NSMutableArray *sizes = [NSMutableArray array], *rates = [NSMutableArray array];
	const struct spa_pod_prop *prop;
	const struct spa_pod_object *object = (const struct spa_pod_object *) param;
	SPA_POD_OBJECT_FOREACH(object, prop) {
		uint32_t count, choice;
		if (prop->key == SPA_FORMAT_VIDEO_format) {
			const uint32_t *ids = podValues(prop, &count, &choice);
			// The first value is the default; take the first format the converter knows.
			for (uint32_t i = 0; i < count && rawFormat == 0; i++) {
				if (ids[i] == SPA_VIDEO_FORMAT_YUY2 || ids[i] == SPA_VIDEO_FORMAT_UYVY || ids[i] == SPA_VIDEO_FORMAT_NV12 ||
				    ids[i] == SPA_VIDEO_FORMAT_I420)
					rawFormat = ids[i];
			}
		} else if (prop->key == SPA_FORMAT_VIDEO_size) {
			const struct spa_rectangle *r = podValues(prop, &count, &choice);
			if (choice == SPA_CHOICE_Range && count >= 3) {
				// A camera with any size between two: the usual sizes within.
				static const int common[][2] = {{1920, 1080}, {1280, 720}, {960, 540}, {640, 480}, {640, 360}, {320, 240}};
				for (size_t i = 0; i < sizeof(common) / sizeof(common[0]); i++) {
					if (common[i][0] >= (int) r[1].width && common[i][0] <= (int) r[2].width &&
					    common[i][1] >= (int) r[1].height && common[i][1] <= (int) r[2].height)
						[sizes addObject: @[@(common[i][0]), @(common[i][1])]];
				}
			} else {
				uint32_t first = (choice == SPA_CHOICE_None) ? 0 : 1;
				for (uint32_t i = (count > 1 ? first : 0); i < count; i++)
					[sizes addObject: @[@(r[i].width), @(r[i].height)]];
			}
		} else if (prop->key == SPA_FORMAT_VIDEO_framerate) {
			const struct spa_fraction *f = podValues(prop, &count, &choice);
			if (choice == SPA_CHOICE_Range && count >= 3) {
				double low = f[1].denom ? (double) f[1].num / f[1].denom : 0;
				double high = f[2].denom ? (double) f[2].num / f[2].denom : 0;
				static const double common[] = {60, 30, 25, 24, 20, 15, 10, 5};
				for (size_t i = 0; i < sizeof(common) / sizeof(common[0]); i++) {
					if (common[i] >= low && common[i] <= high)
						[rates addObject: @(common[i])];
				}
			} else {
				uint32_t first = (choice == SPA_CHOICE_None) ? 0 : 1;
				for (uint32_t i = (count > 1 ? first : 0); i < count; i++) {
					if (f[i].denom != 0 && f[i].num != 0)
						[rates addObject: @((double) f[i].num / f[i].denom)];
				}
			}
		}
	}
	if (mediaSubtype == SPA_MEDIA_SUBTYPE_raw && rawFormat == 0)
		return;
	for (NSArray *size in sizes) {
		[node.formats addObject: @{
			@"width" : size[0], @"height" : size[1], @"mjpg" : @(mediaSubtype == SPA_MEDIA_SUBTYPE_mjpg),
			@"rawFormat" : @(rawFormat), @"rates" : [[NSOrderedSet orderedSetWithArray: rates] array],
		}];
	}
}

// The registry announces a node with some of its properties; the node's information has all of them (the
// USB ids and bus of its device among them).
static void nodeInfo(void *data, const struct pw_node_info *info)
{
	AVCaptureCameraNode *node = (AVCaptureCameraNode *) data;
	if (info == NULL || info->props == NULL || !(info->change_mask & PW_NODE_CHANGE_MASK_PROPS))
		return;
	NSMutableDictionary *props = [[node.props mutableCopy] autorelease] ?: [NSMutableDictionary dictionary];
	[props addEntriesFromDictionary: dictionaryFromSpaDict(info->props)];
	node.props = props;
}

static const struct pw_node_events nodeEvents = {
	PW_VERSION_NODE_EVENTS,
	.info = nodeInfo,
	.param = nodeParam,
};

@implementation AVCaptureCameraBackend

- (const struct darling_pipewire *) pipeWire {
	return pw;
}

+ (instancetype) sharedBackend {
	static AVCaptureCameraBackend *shared;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		const struct darling_pipewire *table = DarlingPipeWireLoad();
		if (table != NULL)
			shared = [[AVCaptureCameraBackend alloc] initWithPipeWire: table];
	});
	return shared;
}

static void *loopThread(void *arg)
{
	AVCaptureCameraBackend *self = (AVCaptureCameraBackend *) arg;
	pthread_setname_np("AVFoundation camera (PipeWire)");
	self->loopThreadID = pthread_self();
	pw_loop_enter(self->loop);
	for (;;)
		pw_loop_iterate(self->loop, -1);
	return NULL;
}

static void registryGlobal(void *data, uint32_t id, uint32_t permissions, const char *type, uint32_t version,
                           const struct spa_dict *props);
static void registryGlobalRemove(void *data, uint32_t id);
static void coreDone(void *data, uint32_t id, int seq);
static void coreError(void *data, uint32_t id, int seq, int res, const char *message);

static const struct pw_registry_events registryEvents = {
	PW_VERSION_REGISTRY_EVENTS,
	.global = registryGlobal,
	.global_remove = registryGlobalRemove,
};
static const struct pw_core_events coreEvents = {
	PW_VERSION_CORE_EVENTS,
	.done = coreDone,
	.error = coreError,
};

- (instancetype) initWithPipeWire: (const struct darling_pipewire *) table {
	if (!(self = [super init]))
		return nil;
	pw = table;
	condition = [NSCondition new];
	nodes = [NSMutableDictionary new];
	cameras = [NSArray new];
	mainLoop = pw->main_loop_new(NULL);
	loop = mainLoop ? pw->main_loop_get_loop(mainLoop) : NULL;
	context = loop ? pw->context_new(loop, NULL, 0) : NULL;
	core = context ? pw->context_connect(context, NULL, 0) : NULL;
	if (core == NULL) {
		NSLog(@"AVFoundation: cannot connect to PipeWire; there are no cameras");
		[self release];
		return nil;
	}
	spa_zero(coreListener);
	pw_core_add_listener(core, &coreListener, &coreEvents, self);
	registry = pw_core_get_registry(core, PW_VERSION_REGISTRY, 0);
	spa_zero(registryListener);
	pw_registry_add_listener(registry, &registryListener, &registryEvents, self);
	pendingSync = pw_core_sync(core, PW_ID_CORE, 0);

	pthread_t thread;
	pthread_attr_t attributes;
	pthread_attr_init(&attributes);
	pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED);
	pthread_create(&thread, &attributes, loopThread, self);
	pthread_attr_destroy(&attributes);
	return self;
}

// Runs the block on the loop thread and returns when it has run. Waiting is done here, with a semaphore: whether
// the host's pw_loop_invoke(..., block = true) waits depends on it recognising the calling thread, which it does
// by glibc's thread identity, not reliable for Darling's threads; when it returned early, the caller released the
// block while it was still queued, and the loop later ran freed memory (Microsoft Teams crashed stopping a
// camera stream).
- (void) runBlockOnLoop: (void (^)(void)) block {
	if (pthread_equal(pthread_self(), loopThreadID)) {
		block();
		return;
	}
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	void (^job)(void) = [^{
		block();
		dispatch_semaphore_signal(done);
	} copy];
	int res = pw_loop_invoke(loop, invokeBlock, 0, NULL, 0, false, job);
	if (res < 0 && res != -EINPROGRESS) {
		// Not queued and not run: nobody else will release it.
		NSLog(@"AVFoundation: the camera loop did not take a request (%d)", res);
		[job release];
		dispatch_release(done);
		return;
	}
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	dispatch_release(done);
}

- (NSArray<AVCaptureCameraInfo *> *) cameras {
	[condition lock];
	NSDate *limit = [NSDate dateWithTimeIntervalSinceNow: 3];
	while (!enumerated && [condition waitUntilDate: limit])
		;
	if (!enumerated)
		NSLog(@"AVFoundation: PipeWire did not list its cameras in time");
	NSArray *result = [[cameras retain] autorelease];
	[condition unlock];
	return result;
}

// Loop thread. A node is a camera when it is a video source that captures (not a screen cast stream).
static BOOL isCameraNode(NSDictionary *props)
{
	NSString *mediaClass = props[@PW_KEY_MEDIA_CLASS];
	NSString *role = props[@PW_KEY_MEDIA_ROLE];
	return [mediaClass isEqualToString: @"Video/Source"] && (role == nil || [role isEqualToString: @"Camera"]);
}

static void registryGlobal(void *data, uint32_t id, uint32_t permissions, const char *type, uint32_t version,
                           const struct spa_dict *props)
{
	AVCaptureCameraBackend *self = (AVCaptureCameraBackend *) data;
	if (strcmp(type, PW_TYPE_INTERFACE_Node) != 0)
		return;
	NSDictionary *properties = dictionaryFromSpaDict(props);
	if (!isCameraNode(properties))
		return;
	AVCaptureCameraNode *node = [[AVCaptureCameraNode new] autorelease];
	node->id = id;
	node->serial = (uint32_t) [properties[@PW_KEY_OBJECT_SERIAL] longLongValue];
	node->priority = [properties[@PW_KEY_PRIORITY_SESSION] intValue];
	node.props = properties;
	node.formats = [NSMutableArray array];
	node->proxy = pw_registry_bind(self->registry, id, PW_TYPE_INTERFACE_Node, PW_VERSION_NODE, 0);
	if (node->proxy == NULL)
		return;
	spa_zero(node->listener);
	self->pw->proxy_add_object_listener((struct pw_proxy *) node->proxy, &node->listener, &nodeEvents, node);
	pw_node_enum_params(node->proxy, 0, SPA_PARAM_EnumFormat, 0, UINT32_MAX, NULL);
	[self->nodes setObject: node forKey: @(id)];
	// The formats arrive before the answer to a sync sent after the request.
	self->pendingSync = pw_core_sync(self->core, PW_ID_CORE, self->pendingSync);
}

static void registryGlobalRemove(void *data, uint32_t id)
{
	AVCaptureCameraBackend *self = (AVCaptureCameraBackend *) data;
	AVCaptureCameraNode *node = [self->nodes objectForKey: @(id)];
	if (node == nil)
		return;
	self->pw->proxy_destroy((struct pw_proxy *) node->proxy);
	[self->nodes removeObjectForKey: @(id)];
	[self publishCameras];
}

static void coreDone(void *data, uint32_t id, int seq)
{
	AVCaptureCameraBackend *self = (AVCaptureCameraBackend *) data;
	if (id != PW_ID_CORE || seq != self->pendingSync)
		return;
	[self publishCameras];
}

static void coreError(void *data, uint32_t id, int seq, int res, const char *message)
{
	NSLog(@"AVFoundation: PipeWire error on object %u: %s", id, message ? message : "");
}

static int parseHex(NSString *value)
{
	unsigned int result = 0;
	if (value != nil)
		[[NSScanner scannerWithString: value] scanHexInt: &result];
	return (int) result;
}

// Loop thread: the cameras from the nodes. Nodes of one device (a USB camera with several video functions)
// are one camera, the node the session manager ranks highest.
- (void) publishCameras {
	NSMutableDictionary<NSString *, AVCaptureCameraNode *> *byDevice = [NSMutableDictionary dictionary];
	for (AVCaptureCameraNode *node in [nodes allValues]) {
		if ([node.formats count] == 0)
			continue;
		NSDictionary *props = node.props;
		NSString *key = props[@"api.v4l2.cap.bus_info"] ?: props[@PW_KEY_DEVICE_BUS_PATH] ?: props[@PW_KEY_NODE_NAME] ?: @"";
		AVCaptureCameraNode *other = byDevice[key];
		if (other == nil || node->priority > other->priority || (node->priority == other->priority && node->id < other->id))
			byDevice[key] = node;
	}

	NSMutableArray<AVCaptureCameraInfo *> *list = [NSMutableArray array];
	for (AVCaptureCameraNode *node in [byDevice allValues]) {
		NSDictionary *props = node.props;
		AVCaptureCameraInfo *info = [[AVCaptureCameraInfo new] autorelease];
		NSString *name = props[@PW_KEY_NODE_NICK] ?: props[@PW_KEY_NODE_DESCRIPTION] ?: @"Camera";
		info.localizedName = name;
		int vendor = parseHex(props[@PW_KEY_DEVICE_VENDOR_ID]), product = parseHex(props[@PW_KEY_DEVICE_PRODUCT_ID]);
		NSString *busInfo = props[@"api.v4l2.cap.bus_info"] ?: @"";
		// macOS names a USB camera "0x<location ID><vendor ID><product ID>" in hex (8, 4 and 4 digits), and
		// applications read the USB ids from the end of it (Chromium labels the camera "Name (vvvv:pppp)").
		// The location is where it is plugged in: here a hash of its USB bus path, stable across restarts.
		NSString *location = [busInfo length] ? busInfo : (props[@PW_KEY_NODE_NAME] ?: @"");
		uint32_t hash = 2166136261u; // FNV-1a
		for (const char *c = [location UTF8String]; c && *c; c++)
			hash = (hash ^ (uint8_t) *c) * 16777619u;
		info.uniqueID = (vendor || product)
			? [NSString stringWithFormat: @"0x%08x%04x%04x", hash, vendor & 0xffff, product & 0xffff]
			: (props[@PW_KEY_NODE_NAME] ?: [NSString stringWithFormat: @"pipewire-%u", node->serial]);
		info.usb = [busInfo hasPrefix: @"usb-"] || [props[@PW_KEY_DEVICE_BUS] isEqualToString: @"usb"];
		// macOS names a USB camera's model after its USB ids, in decimal.
		info.modelID = (vendor || product) ? [NSString stringWithFormat: @"UVC Camera VendorID_%d ProductID_%d", vendor, product]
		                                   : name;
		info.manufacturer = props[@PW_KEY_DEVICE_VENDOR_NAME] ?: @"";
		info.serial = node->serial;

		NSMutableDictionary<NSString *, AVCaptureCameraMode *> *modes = [NSMutableDictionary dictionary];
		for (NSDictionary *format in node.formats) {
			NSString *key = [NSString stringWithFormat: @"%@x%@", format[@"width"], format[@"height"]];
			AVCaptureCameraMode *mode = modes[key];
			if (mode == nil) {
				mode = [[AVCaptureCameraMode new] autorelease];
				mode.width = [format[@"width"] intValue];
				mode.height = [format[@"height"] intValue];
				modes[key] = mode;
			}
			NSArray *rates = format[@"rates"];
			if ([format[@"mjpg"] boolValue])
				mode.mjpgRates = [[NSOrderedSet orderedSetWithArray: [(mode.mjpgRates ?: @[]) arrayByAddingObjectsFromArray: rates]] array];
			else if (mode.rawFormat == 0 || mode.rawFormat == [format[@"rawFormat"] unsignedIntValue]) {
				mode.rawFormat = [format[@"rawFormat"] unsignedIntValue];
				mode.rawRates = [[NSOrderedSet orderedSetWithArray: [(mode.rawRates ?: @[]) arrayByAddingObjectsFromArray: rates]] array];
			}
		}
		info.modes = [[modes allValues] sortedArrayUsingComparator: ^NSComparisonResult(AVCaptureCameraMode *a, AVCaptureCameraMode *b) {
			long pa = (long) a.width * a.height, pb = (long) b.width * b.height;
			return pa > pb ? NSOrderedAscending : pa < pb ? NSOrderedDescending : NSOrderedSame;
		}];
		[list addObject: info];
	}
	[list sortUsingComparator: ^NSComparisonResult(AVCaptureCameraInfo *a, AVCaptureCameraInfo *b) {
		return [a.uniqueID compare: b.uniqueID];
	}];

	[condition lock];
	NSArray *old = [cameras autorelease];
	cameras = [list copy];
	BOOL first = !enumerated;
	enumerated = YES;
	[condition broadcast];
	[condition unlock];

	if (first)
		return;
	NSSet *oldIDs = [NSSet setWithArray: [old valueForKey: @"uniqueID"]];
	NSSet *newIDs = [NSSet setWithArray: [list valueForKey: @"uniqueID"]];
	NSMutableArray *added = [NSMutableArray array];
	for (AVCaptureCameraInfo *info in list) {
		if (![oldIDs containsObject: info.uniqueID])
			[added addObject: info];
	}
	NSMutableSet *removed = [[oldIDs mutableCopy] autorelease];
	[removed minusSet: newIDs];
	if ([added count] == 0 && [removed count] == 0)
		return;
	NSDictionary *userInfo = @{ @"added" : added, @"removed" : [removed allObjects] };
	dispatch_async(dispatch_get_main_queue(), ^{
		[[NSNotificationCenter defaultCenter] postNotificationName: AVCaptureCameraBackendCamerasChangedNotification
		                                                    object: self
		                                                  userInfo: userInfo];
	});
}

- (AVCaptureCameraStream *) startStreamForCamera: (AVCaptureCameraInfo *) camera
                                           width: (int) width
                                          height: (int) height
                                             fps: (double) fps
                                         handler: (AVCaptureCameraFrameHandler) handler {
	AVCaptureCameraMode *mode = nil;
	for (AVCaptureCameraMode *candidate in camera.modes) {
		if (candidate.width == width && candidate.height == height)
			mode = candidate;
	}
	if (mode == nil)
		return nil;
	// Uncompressed frames when the camera delivers them at the rate, JPEG pictures otherwise.
	BOOL useRaw = NO;
	for (NSNumber *rate in mode.rawRates) {
		if ([rate doubleValue] + 0.01 >= fps)
			useRaw = YES;
	}
	if (!useRaw && [mode.mjpgRates count] == 0)
		useRaw = YES;
	double rate = fps;
	NSArray *rates = useRaw ? mode.rawRates : mode.mjpgRates;
	if (![rates containsObject: @(fps)]) {
		// The lowest rate of the mode that is at least the one asked for, else its highest.
		double best = 0;
		for (NSNumber *candidate in rates)
			if ([candidate doubleValue] >= fps && (best == 0 || [candidate doubleValue] < best))
				best = [candidate doubleValue];
		rate = best > 0 ? best : [[rates firstObject] doubleValue];
	}
	struct spa_fraction fraction = SPA_FRACTION((uint32_t) lround(rate * 1000), 1000);
	if (fabs(rate - round(rate)) < 0.001)
		fraction = SPA_FRACTION((uint32_t) lround(rate), 1);

	AVCaptureCameraStream *result = [[AVCaptureCameraStream new] autorelease];
	result.backend = self;
	result->handler = [handler copy];
	uint32_t serial = camera.serial;
	uint32_t rawFormat = mode.rawFormat;
	__block int status = -1;
	[self runBlockOnLoop: ^{
		char target[32];
		snprintf(target, sizeof(target), "%u", serial);
		NSString *app = [[NSProcessInfo processInfo] processName];
		struct pw_properties *props = pw->properties_new(PW_KEY_MEDIA_TYPE, "Video", PW_KEY_MEDIA_CATEGORY, "Capture",
			PW_KEY_MEDIA_ROLE, "Camera", PW_KEY_TARGET_OBJECT, target, PW_KEY_APP_NAME, [app UTF8String], NULL);
		result->stream = pw->stream_new(core, [app UTF8String], props);
		if (result->stream == NULL)
			return;
		spa_zero(result->listener);
		pw->stream_add_listener(result->stream, &result->listener, &streamEvents, result);
		uint8_t buffer[512];
		struct spa_pod_builder builder = SPA_POD_BUILDER_INIT(buffer, sizeof(buffer));
		const struct spa_pod *params[1];
		if (useRaw)
			params[0] = spa_pod_builder_add_object(&builder, SPA_TYPE_OBJECT_Format, SPA_PARAM_EnumFormat,
				SPA_FORMAT_mediaType, SPA_POD_Id(SPA_MEDIA_TYPE_video),
				SPA_FORMAT_mediaSubtype, SPA_POD_Id(SPA_MEDIA_SUBTYPE_raw),
				SPA_FORMAT_VIDEO_format, SPA_POD_Id(rawFormat),
				SPA_FORMAT_VIDEO_size, SPA_POD_Rectangle(&SPA_RECTANGLE((uint32_t) width, (uint32_t) height)),
				SPA_FORMAT_VIDEO_framerate, SPA_POD_Fraction(&fraction));
		else
			params[0] = spa_pod_builder_add_object(&builder, SPA_TYPE_OBJECT_Format, SPA_PARAM_EnumFormat,
				SPA_FORMAT_mediaType, SPA_POD_Id(SPA_MEDIA_TYPE_video),
				SPA_FORMAT_mediaSubtype, SPA_POD_Id(SPA_MEDIA_SUBTYPE_mjpg),
				SPA_FORMAT_VIDEO_size, SPA_POD_Rectangle(&SPA_RECTANGLE((uint32_t) width, (uint32_t) height)),
				SPA_FORMAT_VIDEO_framerate, SPA_POD_Fraction(&fraction));
		status = pw->stream_connect(result->stream, SPA_DIRECTION_INPUT, PW_ID_ANY,
			PW_STREAM_FLAG_AUTOCONNECT | PW_STREAM_FLAG_MAP_BUFFERS, params, 1);
	}];
	if (status < 0) {
		NSLog(@"AVFoundation: cannot start the camera %@ at %dx%d %.3g fps (%d)", camera.localizedName, width, height, rate, status);
		[result stop];
		return nil;
	}
	return result;
}

@end

#else // !DARLING_HAVE_PIPEWIRE

@implementation AVCaptureCameraStream
- (void) stop {
}
@end

@implementation AVCaptureCameraBackend
+ (instancetype) sharedBackend {
	return nil;
}
- (NSArray<AVCaptureCameraInfo *> *) cameras {
	return @[];
}
- (AVCaptureCameraStream *) startStreamForCamera: (AVCaptureCameraInfo *) camera width: (int) width height: (int) height
                                             fps: (double) fps handler: (AVCaptureCameraFrameHandler) handler {
	return nil;
}
@end

#endif
