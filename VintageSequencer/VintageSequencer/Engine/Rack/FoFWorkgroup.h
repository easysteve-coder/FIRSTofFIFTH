// Beitritt eines Strangs zum Audio-Workgroup des Ausgabegeräts (v1.20.226, paralleles Rendern).
// Swift sieht die os_workgroup-Funktionen nicht; diese Hülle hält das Token in einem eigenen Speicher.
#include <os/workgroup.h>
#include <CoreAudio/CoreAudio.h>

/// Workgroup des Audio-Threads eines Geräts (kAudioDevicePropertyIOThreadOSWorkgroup); NULL ohne. Der Aufrufer
/// übernimmt die Referenz (+1, Codex 13a-07) — Swift gibt sie über ARC frei.
OS_OBJECT_RETURNS_RETAINED os_workgroup_t _Nullable FoFDeviceWorkgroup(AudioObjectID device);
/// Tritt bei; Rückgabe ein Token (freigeben mit FoFWorkgroupLeave), NULL bei Fehler.
void *_Nullable FoFWorkgroupJoin(os_workgroup_t _Nonnull wg);
void FoFWorkgroupLeave(os_workgroup_t _Nonnull wg, void *_Nonnull token);
