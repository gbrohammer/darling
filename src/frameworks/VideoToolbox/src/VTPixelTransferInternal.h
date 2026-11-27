// The VTSession property calls of a VTPixelTransferSession (VTPixelTransferSession.c), for VTSessions.c.
#ifndef VT_PIXEL_TRANSFER_INTERNAL_H
#define VT_PIXEL_TRANSFER_INTERNAL_H

#include <VideoToolbox/VTSession.h>

OSStatus VTPixelTransferSessionSetPropertyInternal(VTSessionRef session, CFStringRef key, CFTypeRef value);
OSStatus VTPixelTransferSessionSetPropertiesInternal(VTSessionRef session, CFDictionaryRef dictionary);
OSStatus VTPixelTransferSessionCopyPropertyInternal(VTSessionRef session, CFStringRef key, CFAllocatorRef allocator, void *valueOut);
OSStatus VTPixelTransferSessionCopySupportedPropertyDictionaryInternal(VTSessionRef session, CFDictionaryRef *dictionaryOut);

#endif
