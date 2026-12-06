#ifndef CMultitouchBridge_h
#define CMultitouchBridge_h

#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>
#include <stdbool.h>

typedef struct {
    float x;
    float y;
} MTPoint;

typedef struct {
    MTPoint position;
    MTPoint velocity;
} MTVector;

typedef enum {
    MTTouchStateNotTouching = 0,
    MTTouchStateStarting = 1,
    MTTouchStateHovering = 2,
    MTTouchStateMaking = 3,
    MTTouchStateTouching = 4,
    MTTouchStateBreaking = 5,
    MTTouchStateLingering = 6,
    MTTouchStateLeaving = 7
} MTTouchState;

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t pathIndex;
    int32_t state;
    int32_t fingerID;
    int32_t handID;
    MTVector normalizedVector;
    float zTotal;
    int32_t field9;
    float angle;
    float majorAxis;
    float minorAxis;
    MTVector absoluteVector;
    int32_t field14;
    int32_t field15;
    float zDensity;
} MTTouch;

typedef void *MTDeviceRef;
typedef int (*MTFrameCallbackFunction)(MTDeviceRef device, MTTouch *data, int nFingers, double timestamp, int frame);

#endif /* CMultitouchBridge_h */
