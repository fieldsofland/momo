#ifndef CMULTITOUCH_H
#define CMULTITOUCH_H

#include <stdint.h>
#include <stdbool.h>
#include <CoreFoundation/CoreFoundation.h>

typedef struct {
    float x;
    float y;
} MPPoint;

typedef struct {
    MPPoint position;
    MPPoint velocity;
} MPVector;

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t identifier;
    int32_t state;
    int32_t fingerId;
    int32_t handId;
    MPVector normalizedVector;
    float zTotal;
    int32_t field9;
    float angle;
    float majorAxis;
    float minorAxis;
    MPVector absoluteVector;
    int32_t field14;
    int32_t field15;
    float zDensity;
} MPMTTouch;

typedef void (*MPMTFrameCallback)(
    const MPMTTouch *touches,
    int32_t count,
    double timestamp,
    int32_t frame,
    void *context
);

bool mp_mt_is_available(void);
bool mp_mt_start(MPMTFrameCallback callback, void *context);
void mp_mt_stop(void);

#endif
