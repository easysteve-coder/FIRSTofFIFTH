// Fehlergrenze für AVAudioEngine-Aufrufe, die ObjC-Ausnahmen werfen (v1.18.38).
//
// Jede Funktion führt genau eine Framework-Operation in @try aus; zwischen Wurfstelle und
// @catch liegt kein Swift-Code (Apple: ObjC-Ausnahmen nur in Objective-C behandeln).
// Rückgabe: nil bei Erfolg, sonst Beschreibung der Ausnahme. Nur Main, nie Tick/Render.
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

NSString *_Nullable FoFEngineConnect(AVAudioEngine *engine, AVAudioNode *from, AVAudioNode *to,
                                     AVAudioFormat *_Nullable format);
/// Mehrere Ziele (v1.20.158, Sends): Ausgangsbus `fromBus` von `from` auf alle `points`; ersetzt die
/// bisherigen Abgänge dieses Busses.
NSString *_Nullable FoFEngineConnectPoints(AVAudioEngine *engine, AVAudioNode *from,
                                           NSArray<AVAudioConnectionPoint *> *points, AVAudioNodeBus fromBus,
                                           AVAudioFormat *_Nullable format);
/// Busgenau (v1.19.0, Multi-Out): Ausgangsbus `fromBus` von `from` auf Eingangsbus `toBus` von `to`.
NSString *_Nullable FoFEngineConnectBus(AVAudioEngine *engine, AVAudioNode *from, AVAudioNodeBus fromBus,
                                        AVAudioNode *to, AVAudioNodeBus toBus, AVAudioFormat *_Nullable format);
/// Trennt nur den Eingangsbus `bus` von `node` (die übrigen Abgänge der Quelle bleiben).
NSString *_Nullable FoFEngineDisconnectInputBus(AVAudioEngine *engine, AVAudioNode *node, AVAudioNodeBus bus);
/// Ziele eines Ausgangsbusses (v1.20.159). Wirft die Abfrage (gemessen: Verteiler mit nur einem Ziel,
/// „numSplitterConnections == 0 || > 1“), nil und die Beschreibung in `fault`.
NSArray<AVAudioConnectionPoint *> *_Nullable FoFEngineOutputPoints(AVAudioEngine *engine, AVAudioNode *node,
                                                                   AVAudioNodeBus bus,
                                                                   NSString *_Nullable *_Nullable fault);
NSString *_Nullable FoFEngineDisconnectOutput(AVAudioEngine *engine, AVAudioNode *node);
NSString *_Nullable FoFEngineDisconnectInput(AVAudioEngine *engine, AVAudioNode *node);
NSString *_Nullable FoFEngineAttach(AVAudioEngine *engine, AVAudioNode *node);
NSString *_Nullable FoFEngineDetach(AVAudioEngine *engine, AVAudioNode *node);
/// prepare + start. Ein NSError von `start` kommt über `error`, eine Ausnahme als Rückgabe.
NSString *_Nullable FoFEnginePrepareAndStart(AVAudioEngine *engine, NSError *_Nullable *_Nullable error);
NSString *_Nullable FoFEngineStop(AVAudioEngine *engine);
/// Hält den Renderweg an, ohne Ressourcen freizugeben (v1.20.149); kehrt erst zurück, wenn kein
/// Renderdurchlauf mehr läuft.
NSString *_Nullable FoFEnginePause(AVAudioEngine *engine);

#if DEBUG
/// Tests: trifft der Block auf einen der Knoten zu, wirft `FoFEngineConnect` innerhalb seines
/// @try (Fehlerinjektion an der Stelle des echten Aufrufs). nil = aus.
extern bool (^_Nullable FoFConnectFaultHook)(AVAudioNode *node);
/// Tests: nur busgenaue Anschlüsse (`FoFEngineConnectBus`, Aux-Eingang), geprüft am Ziel.
extern bool (^_Nullable FoFConnectBusFaultHook)(AVAudioNode *target);
/// Tests: wie oben für `FoFEngineDetach` und `FoFEngineDisconnectInput` (Aufräumfehler).
extern bool (^_Nullable FoFCleanupFaultHook)(AVAudioNode *node);
/// Tests: `FoFEngineStop` wirft, solange der Block true liefert.
extern bool (^_Nullable FoFStopFaultHook)(void);
#endif

NS_ASSUME_NONNULL_END
