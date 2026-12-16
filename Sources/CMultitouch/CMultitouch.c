#include "CMultitouch.h"
#include <dlfcn.h>
#include <pthread.h>
#include <stdlib.h>

typedef void *MTDeviceRef;
typedef int (*MTContactCallbackFunction)(int device, MPMTTouch *data, int nFingers, double timestamp, int frame);

typedef CFArrayRef (*MTDeviceCreateListFn)(void);
typedef void (*MTRegisterContactFrameCallbackFn)(MTDeviceRef, MTContactCallbackFunction);
typedef void (*MTUnregisterContactFrameCallbackFn)(MTDeviceRef, MTContactCallbackFunction);
typedef void (*MTDeviceStartFn)(MTDeviceRef, int);
typedef void (*MTDeviceStopFn)(MTDeviceRef);

static void *g_mt_handle = NULL;
static MTDeviceCreateListFn g_create_list = NULL;
static MTRegisterContactFrameCallbackFn g_register_cb = NULL;
static MTUnregisterContactFrameCallbackFn g_unregister_cb = NULL;
static MTDeviceStartFn g_start_dev = NULL;
static MTDeviceStopFn g_stop_dev = NULL;

static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static MPMTFrameCallback g_user_callback = NULL;
static void *g_user_context = NULL;
static CFArrayRef g_active_devices = NULL;
static bool g_running = false;

static bool load_framework_locked(void) {
    if (g_mt_handle != NULL) {
        return g_create_list && g_register_cb && g_start_dev && g_stop_dev;
    }
    g_mt_handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY);
    if (!g_mt_handle) {
        return false;
    }
    g_create_list = (MTDeviceCreateListFn)dlsym(g_mt_handle, "MTDeviceCreateList");
    g_register_cb = (MTRegisterContactFrameCallbackFn)dlsym(g_mt_handle, "MTRegisterContactFrameCallback");
    g_unregister_cb = (MTUnregisterContactFrameCallbackFn)dlsym(g_mt_handle, "MTUnregisterContactFrameCallback");
    g_start_dev = (MTDeviceStartFn)dlsym(g_mt_handle, "MTDeviceStart");
    g_stop_dev = (MTDeviceStopFn)dlsym(g_mt_handle, "MTDeviceStop");
    return g_create_list && g_register_cb && g_start_dev && g_stop_dev;
}

static int internal_mt_callback(int device, MPMTTouch *data, int nFingers, double timestamp, int frame) {
    (void)device;
    MPMTFrameCallback cb = NULL;
    void *ctx = NULL;
    pthread_mutex_lock(&g_lock);
    if (g_running) {
        cb = g_user_callback;
        ctx = g_user_context;
    }
    pthread_mutex_unlock(&g_lock);

    if (cb != NULL) {
        cb(data, nFingers, timestamp, frame, ctx);
    }
    return 0;
}

bool mp_mt_is_available(void) {
    pthread_mutex_lock(&g_lock);
    bool ok = load_framework_locked();
    if (ok) {
        CFArrayRef list = g_create_list();
        ok = (list != NULL && CFArrayGetCount(list) > 0);
        if (list != NULL) {
            CFRelease(list);
        }
    }
    pthread_mutex_unlock(&g_lock);
    return ok;
}

bool mp_mt_start(MPMTFrameCallback callback, void *context) {
    pthread_mutex_lock(&g_lock);
    if (g_running) {
        g_user_callback = callback;
        g_user_context = context;
        pthread_mutex_unlock(&g_lock);
        return true;
    }
    if (!load_framework_locked()) {
        pthread_mutex_unlock(&g_lock);
        return false;
    }
    CFArrayRef list = g_create_list();
    if (list == NULL || CFArrayGetCount(list) == 0) {
        if (list != NULL) CFRelease(list);
        pthread_mutex_unlock(&g_lock);
        return false;
    }

    g_user_callback = callback;
    g_user_context = context;
    g_active_devices = list;
    g_running = true;

    CFIndex count = CFArrayGetCount(list);
    for (CFIndex i = 0; i < count; i++) {
        MTDeviceRef dev = (MTDeviceRef)CFArrayGetValueAtIndex(list, i);
        g_register_cb(dev, internal_mt_callback);
        g_start_dev(dev, 0);
    }
    pthread_mutex_unlock(&g_lock);
    return true;
}

void mp_mt_stop(void) {
    pthread_mutex_lock(&g_lock);
    if (!g_running) {
        pthread_mutex_unlock(&g_lock);
        return;
    }
    g_running = false;
    g_user_callback = NULL;
    g_user_context = NULL;
    CFArrayRef list = g_active_devices;
    g_active_devices = NULL;
    pthread_mutex_unlock(&g_lock);

    if (list != NULL) {
        CFIndex count = CFArrayGetCount(list);
        for (CFIndex i = 0; i < count; i++) {
            MTDeviceRef dev = (MTDeviceRef)CFArrayGetValueAtIndex(list, i);
            if (g_unregister_cb) {
                g_unregister_cb(dev, internal_mt_callback);
            }
            if (g_stop_dev) {
                g_stop_dev(dev);
            }
        }
        CFRelease(list);
    }
}
