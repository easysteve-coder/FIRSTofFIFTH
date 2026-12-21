#import "ObjCExceptionBarrier.h"

#if DEBUG
bool (^_Nullable FoFConnectFaultHook)(AVAudioNode *node) = nil;
bool (^_Nullable FoFConnectBusFaultHook)(AVAudioNode *target) = nil;
bool (^_Nullable FoFCleanupFaultHook)(AVAudioNode *node) = nil;
bool (^_Nullable FoFStopFaultHook)(void) = nil;
#define FOF_INJECT_STOP \
    if (FoFStopFaultHook && FoFStopFaultHook()) { @throw [NSException exceptionWithName:@"FoFInjectedFault" reason:@"injected stop" userInfo:nil]; }
#define FOF_INJECT(hook, node) \
    if (hook && hook(node)) { @throw [NSException exceptionWithName:@"FoFInjectedFault" reason:@"injected" userInfo:nil]; }
#else
#define FOF_INJECT(hook, node)
#define FOF_INJECT_STOP
#endif

static NSString *describe(NSException *e) {
    return [NSString stringWithFormat:@"%@: %@", e.name, e.reason ?: @"-"];
}

NSString *_Nullable FoFEngineConnect(AVAudioEngine *engine, AVAudioNode *from, AVAudioNode *to,
                                     AVAudioFormat *_Nullable format) {
    @try {
        FOF_INJECT(FoFConnectFaultHook, from)
        FOF_INJECT(FoFConnectFaultHook, to)
        [engine connect:from to:to format:format];
        return nil;
    } @catch (NSException *e) { return describe(e); }
}

NSString *_Nullable FoFEngineConnectPoints(AVAudioEngine *engine, AVAudioNode *from,
                                           NSArray<AVAudioConnectionPoint *> *points, AVAudioNodeBus fromBus,
                                           AVAudioFormat *_Nullable format) {
    @try {
        FOF_INJECT(FoFConnectFaultHook, from)
        for (AVAudioConnectionPoint *p in points) { if (p.node) { FOF_INJECT(FoFConnectFaultHook, p.node) } }
        [engine connect:from toConnectionPoints:points fromBus:fromBus format:format];
        return nil;
    } @catch (NSException *e) { return describe(e); }
}

NSString *_Nullable FoFEngineConnectBus(AVAudioEngine *engine, AVAudioNode *from, AVAudioNodeBus fromBus,
                                        AVAudioNode *to, AVAudioNodeBus toBus, AVAudioFormat *_Nullable format) {
    @try {
        FOF_INJECT(FoFConnectFaultHook, from)
        FOF_INJECT(FoFConnectFaultHook, to)
        FOF_INJECT(FoFConnectBusFaultHook, to)
        [engine connect:from to:to fromBus:fromBus toBus:toBus format:format];
        return nil;
    } @catch (NSException *e) { return describe(e); }
}

NSString *_Nullable FoFEngineDisconnectInputBus(AVAudioEngine *engine, AVAudioNode *node, AVAudioNodeBus bus) {
    @try {
        FOF_INJECT(FoFCleanupFaultHook, node)
        [engine disconnectNodeInput:node bus:bus];
        return nil;
    } @catch (NSException *e) { return describe(e); }
}

NSArray<AVAudioConnectionPoint *> *_Nullable FoFEngineOutputPoints(AVAudioEngine *engine, AVAudioNode *node,
                                                                   AVAudioNodeBus bus,
                                                                   NSString *_Nullable *_Nullable fault) {
    @try { return [engine outputConnectionPointsForNode:node outputBus:bus]; }
    @catch (NSException *e) { if (fault) { *fault = describe(e); } return nil; }
}

NSString *_Nullable FoFEngineDisconnectOutput(AVAudioEngine *engine, AVAudioNode *node) {
    @try { [engine disconnectNodeOutput:node]; return nil; }
    @catch (NSException *e) { return describe(e); }
}

NSString *_Nullable FoFEngineDisconnectInput(AVAudioEngine *engine, AVAudioNode *node) {
    @try {
        FOF_INJECT(FoFCleanupFaultHook, node)
        [engine disconnectNodeInput:node];
        return nil;
    } @catch (NSException *e) { return describe(e); }
}

NSString *_Nullable FoFEngineAttach(AVAudioEngine *engine, AVAudioNode *node) {
    @try { [engine attachNode:node]; return nil; }
    @catch (NSException *e) { return describe(e); }
}

NSString *_Nullable FoFEngineDetach(AVAudioEngine *engine, AVAudioNode *node) {
    @try {
        FOF_INJECT(FoFCleanupFaultHook, node)
        [engine detachNode:node];
        return nil;
    } @catch (NSException *e) { return describe(e); }
}

NSString *_Nullable FoFEnginePrepareAndStart(AVAudioEngine *engine, NSError *_Nullable *_Nullable error) {
    @try {
        [engine prepare];
        [engine startAndReturnError:error];
        return nil;
    } @catch (NSException *e) { return describe(e); }
}

NSString *_Nullable FoFEnginePause(AVAudioEngine *engine) {
    @try {
        FOF_INJECT_STOP
        [engine pause];
        return nil;
    }
    @catch (NSException *e) { return describe(e); }
}

NSString *_Nullable FoFEngineStop(AVAudioEngine *engine) {
    @try {
        FOF_INJECT_STOP
        [engine stop];
        return nil;
    }
    @catch (NSException *e) { return describe(e); }
}
