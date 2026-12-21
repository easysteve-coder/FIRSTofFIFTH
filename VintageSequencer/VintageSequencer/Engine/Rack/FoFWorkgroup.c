#include "FoFWorkgroup.h"
#include <stdlib.h>

os_workgroup_t FoFDeviceWorkgroup(AudioObjectID device) {
    AudioObjectPropertyAddress a = { kAudioDevicePropertyIOThreadOSWorkgroup, kAudioObjectPropertyScopeGlobal,
                                     kAudioObjectPropertyElementMain };
    os_workgroup_t wg = NULL;
    UInt32 size = sizeof(wg);
    if (AudioObjectGetPropertyData(device, &a, 0, NULL, &size, &wg) != noErr) return NULL;
    return wg;
}

void *FoFWorkgroupJoin(os_workgroup_t wg) {
    os_workgroup_join_token_s *t = calloc(1, sizeof(os_workgroup_join_token_s));
    if (!t) return NULL;
    if (os_workgroup_join(wg, t) != 0) { free(t); return NULL; }
    return t;
}

void FoFWorkgroupLeave(os_workgroup_t wg, void *token) {
    os_workgroup_leave(wg, (os_workgroup_join_token_t)token);
    free(token);
}
