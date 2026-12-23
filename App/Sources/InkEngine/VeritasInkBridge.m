#import "VeritasInkBridge.h"
#import <PencilKit/PencilKit.h>
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <string.h>

// Build 973 offsets and preconditions are recorded in progress/prodrafts-ink-review.md.
// These selectors are undocumented. Keep exceptions on the Objective-C side.
@protocol VInkRuntime <NSObject>
+ (NSDictionary *)inputNames;
+ (NSDictionary *)inkPropertyNames;
- (void)inkFunctionDidChange:(id)function;
- (id)ink;
- (void)setInk:(id)ink;
- (id)sixChannelInk;
@end

static char originalToolKey;

// ProDrafts 5.2.8 build 973, 3599784–3600212. This optional runtime
// contract is isolated from the freehand ink behavior above.
@protocol VGeometryGenerator <NSObject>
- (instancetype)initWithStrokeNoiseSmoothing:(BOOL)enabled;
- (id)strokeFromPoints:(const CGPoint *)points count:(NSUInteger)count ink:(id)ink
            inputScale:(CGFloat)scale strokeClass:(Class)strokeClass;
@end

static BOOL GeometrySignatureMatches(Class cls) {
    SEL initialize = @selector(initWithStrokeNoiseSmoothing:);
    SEL generate = @selector(strokeFromPoints:count:ink:inputScale:strokeClass:);
    if (![cls instancesRespondToSelector:initialize] || ![cls instancesRespondToSelector:generate]) return NO;
    NSMethodSignature *init = [cls instanceMethodSignatureForSelector:initialize];
    NSMethodSignature *make = [cls instanceMethodSignatureForSelector:generate];
    if (init.numberOfArguments != 3 || init.methodReturnType[0] != '@' ||
        make.numberOfArguments != 7 || make.methodReturnType[0] != '@') return NO;
    const char *points = [make getArgumentTypeAtIndex:2];
    if (*points == 'r') ++points;
    const char flag = [init getArgumentTypeAtIndex:2][0];
    const char count = [make getArgumentTypeAtIndex:3][0];
    const char output = [make getArgumentTypeAtIndex:6][0];
    return (flag == 'B' || flag == 'c') &&
        strcmp(points, @encode(CGPoint *)) == 0 && (count == 'q' || count == 'Q') &&
        [make getArgumentTypeAtIndex:4][0] == '@' &&
        strcmp([make getArgumentTypeAtIndex:5], @encode(CGFloat)) == 0 &&
        (output == '#' || output == '@');
}

NSData *VeritasGenerateGeometryInk(NSString *kind, UIColor *color, CGFloat width,
                                   const CGPoint *points, NSInteger count) {
    if (!NSThread.isMainThread || !points || count < 2 || !isfinite(width) || width <= 0) return nil;
    for (NSInteger i = 0; i < count; ++i) {
        if (!isfinite(points[i].x) || !isfinite(points[i].y)) return nil;
    }
    @try {
        PKInkType type;
        if ([kind isEqualToString:@"applePen"]) type = PKInkTypePen;
        else if ([kind isEqualToString:@"pen"]) type = PKInkTypeMonoline;
        else if ([kind isEqualToString:@"pencil"]) type = PKInkTypePencil;
        else if ([kind isEqualToString:@"highlighter"]) type = PKInkTypeMarker;
        else if ([kind isEqualToString:@"fountain"] || [kind isEqualToString:@"calligraphy"]) type = PKInkTypeFountainPen;
        else return nil;

        Class cls = NSClassFromString(@"PKStrokeGenerator");
        if (!cls || !GeometrySignatureMatches(cls)) return nil;
        id<VGeometryGenerator> generator = [(id<VGeometryGenerator>)[cls alloc] initWithStrokeNoiseSmoothing:NO];
        PKInkingTool *tool = [[PKInkingTool alloc] initWithInkType:type color:color width:width];
        if (!generator || !tool.ink) return nil;
        id stroke = [generator strokeFromPoints:points count:(NSUInteger)count ink:tool.ink
                                    inputScale:1.0 strokeClass:PKStroke.class];
        if (![stroke isKindOfClass:PKStroke.class]) return nil;
        return [[[PKDrawing alloc] initWithStrokes:@[stroke]] dataRepresentation];
    } @catch (NSException *exception) {
        return nil;
    }
}

static id InnerCanvas(UIView *canvas) {
    id tiled = nil;
    @try { tiled = [canvas valueForKey:@"_tiledView"]; }
    @catch (NSException *exception) { tiled = nil; }
    if (!tiled) {
        Class tiledClass = NSClassFromString(@"PKTiledView");
        for (UIView *view in canvas.subviews) {
            if (tiledClass && [view isKindOfClass:tiledClass]) { tiled = view; break; }
        }
    }
    id inner = [tiled valueForKey:@"canvasView"];
    return [inner respondsToSelector:@selector(ink)] && [inner respondsToSelector:@selector(setInk:)] ? inner : nil;
}

static id IndependentFunction(id behavior, id original, NSString *input, NSString *property) {
    Class<VInkRuntime> names = (Class<VInkRuntime>)NSClassFromString(@"PKInkProperties");
    if (![names respondsToSelector:@selector(inputNames)] ||
        ![names respondsToSelector:@selector(inkPropertyNames)] ||
        ![behavior respondsToSelector:@selector(inkFunctionDidChange:)]) return nil;
    id inputID = [names inputNames][input];
    id propertyID = [names inkPropertyNames][property];
    NSArray *oldFunctions = [original valueForKey:@"inkFunctions"];
    NSArray *functions = [behavior valueForKey:@"inkFunctions"];
    if (!inputID || !propertyID || ![oldFunctions isKindOfClass:NSArray.class] ||
        ![functions isKindOfClass:NSArray.class]) return nil;
    for (id fn in functions) {
        if ([[fn valueForKey:@"inkInput"] isEqual:inputID] &&
            [[fn valueForKey:@"inkProperty"] isEqual:propertyID] &&
            [[fn valueForKey:@"inputMask"] integerValue] == 1) {
            return [oldFunctions indexOfObjectIdenticalTo:fn] == NSNotFound ? fn : nil;
        }
    }
    return nil;
}

static NSArray *OutputKeys(void) {
    return @[@"minOutputPoints", @"maxOutputPoints", @"outputPoints"];
}

static BOOL FlattenSpeed(id behavior, id original) {
    id fn = IndependentFunction(behavior, original, @"velocity", @"radius");
    if (!fn) return NO;
    for (NSString *key in OutputKeys()) {
        NSArray *points = [fn valueForKey:key];
        if (![points isKindOfClass:NSArray.class] || points.count != 2 ||
            ![points.firstObject isKindOfClass:NSNumber.class]) return NO;
    }
    for (NSString *key in OutputKeys()) {
        id first = [[fn valueForKey:key] firstObject];
        [fn setValue:@[first, first] forKey:key];
    }
    [(id<VInkRuntime>)behavior inkFunctionDidChange:fn];
    return YES;
}

static BOOL SpeedSupported(void) {
    static dispatch_once_t once;
    static BOOL supported;
    dispatch_once(&once, ^{
        @try {
            PKInkingTool *tool = [[PKInkingTool alloc] initWithInkType:PKInkTypePen color:UIColor.blackColor width:2];
            id original = [tool.ink valueForKey:@"behavior"];
            id copy = [original mutableCopy];
            supported = copy && copy != original && FlattenSpeed(copy, original);
        } @catch (NSException *exception) { supported = NO; }
    });
    return supported;
}

static BOOL AdjustPressure(id behavior, id original, BOOL pencil, NSInteger step) {
    id fn = IndependentFunction(behavior, original, pencil ? @"force" : @"force-special",
                                pencil ? @"opacity" : @"radius");
    if (!fn) return NO;
    const double amount = step / 4.0;
    BOOL changed = NO;
    for (NSString *key in OutputKeys()) {
        NSMutableArray<NSNumber *> *values = [[fn valueForKey:key] mutableCopy];
        if (![values isKindOfClass:NSMutableArray.class] || values.count < 2) continue;
        if (pencil) {
            double first = values.firstObject.doubleValue;
            for (NSUInteger i = 1; i < values.count; ++i) {
                double v = values[i].doubleValue;
                values[i] = @(fma(amount * (v - first), 1.0 - v, v));
            }
        } else {
            if (values.count != 2) continue;
            values[1] = @((1.0 + amount) * values[1].doubleValue);
        }
        [fn setValue:values forKey:key];
        changed = YES;
    }
    if (changed) [(id<VInkRuntime>)behavior inkFunctionDidChange:fn];
    return changed;
}

static BOOL Tune(id ink, NSInteger smoothing, NSInteger pressure, BOOL flatten, BOOL pencil,
                 BOOL *complete) {
    id original = [ink valueForKey:@"behavior"];
    id behavior = [original mutableCopy];
    if (!behavior || behavior == original) return NO;
    BOOL changed = NO;
    if (smoothing) {
        id descriptor = [behavior valueForKey:@"smoothingDescriptor"];
        if (descriptor && descriptor != [original valueForKey:@"smoothingDescriptor"]) {
            NSNumber *value = (@[@7, @10, @12])[smoothing - 1];
            [descriptor setValue:value forKey:@"stylusSmoothing"];
            [descriptor setValue:value forKey:@"touchSmoothing"];
            changed = YES;
        } else *complete = NO;
    }
    if (pressure) {
        if (AdjustPressure(behavior, original, pencil, pressure)) changed = YES;
        else *complete = NO;
    }
    if (flatten) {
        if (SpeedSupported() && FlattenSpeed(behavior, original)) changed = YES;
        else *complete = NO;
    }
    if (changed) [ink setValue:behavior forKey:@"behavior"];
    return changed;
}

BOOL VeritasApplyNativeInk(UIView *canvas, NSInteger smoothingStep, NSInteger pressureStep,
                           BOOL flattenSpeed, BOOL pencil) {
    if (!NSThread.isMainThread || smoothingStep < 0 || smoothingStep > 3 ||
        pressureStep < 0 || pressureStep > 4) return NO;
    @try {
        id<VInkRuntime> inner = InnerCanvas(canvas);
        PKInkingTool *tool = [canvas valueForKey:@"tool"];
        if (!inner || ![tool isKindOfClass:PKInkingTool.class]) return NO;
        id source = tool.ink;
        id previous = [inner ink];
        if (objc_getAssociatedObject(previous, &originalToolKey)) [inner setInk:source];
        if (!smoothingStep && !pressureStep && !flattenSpeed) return YES;
        PKInkingTool *duplicate = [[PKInkingTool alloc] initWithInk:source width:tool.width];
        id ink = duplicate.ink;
        BOOL complete = YES;
        if (!ink || ink == source || !Tune(ink, smoothingStep, pressureStep, flattenSpeed, pencil, &complete)) return NO;
        objc_setAssociatedObject(ink, &originalToolKey, tool, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        id priorSix = [inner respondsToSelector:@selector(sixChannelInk)] ? [inner sixChannelInk] : nil;
        [inner setInk:ink];
        id six = [inner respondsToSelector:@selector(sixChannelInk)] ? [inner sixChannelInk] : nil;
        if (six && six != priorSix && six != ink && six != source &&
            [six valueForKey:@"behavior"] != [ink valueForKey:@"behavior"]) {
            if (Tune(six, smoothingStep, pressureStep, flattenSpeed, pencil, &complete)) {
                objc_setAssociatedObject(six, &originalToolKey, tool, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            } else complete = NO;
        }
        return complete;
    } @catch (NSException *exception) {
        return NO;
    }
}

// ProDrafts build 973: 0x49354, 0xa0a14. Only adjust the current contact’s native animation.
@interface VLiveShapeSession : NSObject
@property(nonatomic) BOOL recognizedContact;
@property(nonatomic) BOOL enabled;
@property(nonatomic, weak) UIView *previewOwner;
@property(nonatomic, strong) id animation;
@property(nonatomic, strong) id savedShape;
@property(nonatomic, strong) id savedStrokes;
@property(nonatomic) double savedStart;
@property(nonatomic) double savedDimming;
@property(nonatomic, copy) void (^handler)(void);
@property(nonatomic, strong) NSData *result;
@end
@implementation VLiveShapeSession
@end

static char liveShapeKey;
static BOOL (*originalEnabled)(id, SEL);
static void (*originalDetected)(id, SEL, id, BOOL);
static void (*originalCancelled)(id, SEL, id);

static VLiveShapeSession *ShapeSession(id view) {
    if (!NSThread.isMainThread) return nil;
    while (view) {
        VLiveShapeSession *session = objc_getAssociatedObject(view, &liveShapeKey);
        if (session) return session;
        if (![view isKindOfClass:UIView.class] || [view isKindOfClass:PKCanvasView.class]) break;
        view = [(UIView *)view superview];
    }
    return nil;
}

static BOOL ShapeEnabled(id view, SEL cmd) {
    VLiveShapeSession *session = ShapeSession(view);
    if (!session) return originalEnabled(view, cmd);
    return session.enabled ? YES : originalEnabled(view, cmd);
}

static id ShapeObjectIvar(id obj, const char *name) {
    if (!obj) return nil;
    Ivar field = class_getInstanceVariable(object_getClass(obj), name);
    const char *type = field ? ivar_getTypeEncoding(field) : NULL;
    return type && type[0] == '@' ? object_getIvar(obj, field) : nil;
}

// 973, 0xa0218 / 0xa0ffc. Resolve the layout on the running OS.
static Ivar PreviewField(id obj, const char *name, char encoding, size_t bytes) {
    Class cls = object_getClass(obj);
    Ivar field = cls ? class_getInstanceVariable(cls, name) : NULL;
    const char *type = field ? ivar_getTypeEncoding(field) : NULL;
    if (!type || *type != encoding || (encoding == '@' && type[1] == '?')) return NULL;
    ptrdiff_t offset = ivar_getOffset(field);
    if (offset < (ptrdiff_t)sizeof(void *) || (size_t)offset + bytes > class_getInstanceSize(cls)) return NULL;
    return field;
}

static void *PreviewAddress(id obj, Ivar field) {
    return (unsigned char *)(__bridge void *)obj + ivar_getOffset(field);
}

static double PreviewDouble(id obj, Ivar field) {
    double value;
    memcpy(&value, PreviewAddress(obj, field), sizeof(value));
    return value;
}

static Method ShapeMethod(Class cls, SEL sel, const char *abi);
@protocol VPreviewDisplay <NSObject>
- (void)setNeedsDrawingDisplay;
@end

// 0x9eb04 and 0x9e7b4. Never detach the canvas, restart a crossfade,
// or assign canvas.drawing to display the alternative stroke.
static BOOL UpdatePreview(VLiveShapeSession *session, UIView *view, id shape, NSArray *paths) {
    Ivar slot = PreviewField(view, "_alternativeStrokesAnimation", '@', sizeof(id));
    id animation = slot ? object_getIvar(view, slot) : nil;
    if (!animation || ![animation isKindOfClass:NSClassFromString(@"PKAlternativeStrokesAnimation")] ||
        (session.animation && (session.animation != animation || session.previewOwner != view)) ||
        !ShapeMethod(object_getClass(view), @selector(setNeedsDrawingDisplay), "v@:")) return NO;
    Ivar strokes = PreviewField(animation, "_strokes", '@', sizeof(id));
    Ivar target = PreviewField(animation, "_shape", '@', sizeof(id));
    Ivar start = PreviewField(animation, "_startTime", 'd', sizeof(double));
    Ivar fade = PreviewField(animation, "_fadeDuration", 'd', sizeof(double));
    Ivar dim = PreviewField(animation, "_originalStrokeDimmingFactor", 'd', sizeof(double));
    Ivar cross = PreviewField(animation, "_crossFadeStartTime", 'd', sizeof(double));
    Ivar done = PreviewField(animation, "_forceDone", 'B', 1);
    Ivar accepted = PreviewField(animation, "_accepted", 'B', 1);
    if (!strokes || !target || !start || !fade || !dim || !cross || !done || !accepted ||
        *(unsigned char *)PreviewAddress(animation, done) ||
        *(unsigned char *)PreviewAddress(animation, accepted) || PreviewDouble(animation, cross) != 0) return NO;
    double begin = PreviewDouble(animation, start), duration = PreviewDouble(animation, fade);
    double dimming = PreviewDouble(animation, dim), endOfFade = CACurrentMediaTime() - duration;
    if (!isfinite(begin) || !isfinite(duration) || duration <= 0 ||
        !isfinite(dimming) || !isfinite(endOfFade)) return NO;
    if (shape) {
        if (!session.animation) {
            session.previewOwner = view;
            session.animation = animation;
            session.savedStart = begin;
            session.savedDimming = dimming;
            session.savedShape = object_getIvar(animation, target);
            session.savedStrokes = object_getIvar(animation, strokes);
        }
        begin = fmin(begin, endOfFade);
        dimming = 1.0;
    } else {
        if (session.animation != animation) return NO;
        begin = session.savedStart;
        dimming = session.savedDimming;
        shape = session.savedShape;
        paths = session.savedStrokes;
    }
    if (object_getIvar(animation, strokes) != paths) object_setIvar(animation, strokes, paths);
    if (object_getIvar(animation, target) != shape) object_setIvar(animation, target, shape);
    memcpy(PreviewAddress(animation, start), &begin, sizeof(begin));
    memcpy(PreviewAddress(animation, dim), &dimming, sizeof(dimming));
    [(id<VPreviewDisplay>)view setNeedsDrawingDisplay];
    return YES;
}

static void EndPreview(VLiveShapeSession *session, BOOL cancelled) {
    if (!session.animation) return;
    @try {
        if (cancelled) UpdatePreview(session, session.previewOwner, nil, nil);
    } @catch (NSException *error) { /* Continue native teardown. */ }
    session.animation = nil;
    session.previewOwner = nil;
    session.savedShape = nil;
    session.savedStrokes = nil;
}

static NSData *DetectedInk(id view, id argument, VLiveShapeSession *session) {
    @try {
        id controller = ShapeObjectIvar(view, "_shapeDrawingController") ?: argument;
        id shape = ShapeObjectIvar(controller, "_detectedShape");
        if (![shape respondsToSelector:NSSelectorFromString(@"type")] ||
            ![shape respondsToSelector:NSSelectorFromString(@"strokes")]) return nil;
        NSInteger type = [[shape valueForKey:@"type"] integerValue];
        if (type < 1 || type > 12) return nil;
        NSArray *paths = [shape valueForKey:@"strokes"];
        if (![paths isKindOfClass:NSArray.class] || !paths.count) return nil;
        for (id stroke in paths) if (![stroke isKindOfClass:PKStroke.class]) return nil;
        NSData *result = [[[PKDrawing alloc] initWithStrokes:paths] dataRepresentation];
        if (result) {
            @try {
                if (!UpdatePreview(session, view, shape, paths) &&
                    !ShapeObjectIvar(view, "_alternativeStrokesAnimation")) {
                    // Some deliveries precede installation of the native preview.
                    // Retry once, only while the same shape and contact still own it.
                    __weak UIView *owner = view;
                    void (^contact)(void) = session.handler;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        UIView *current = owner;
                        if (!current || !session.enabled || session.handler != contact ||
                            session.result != result || ShapeSession(current) != session) return;
                        @try {
                            id active = ShapeObjectIvar(current, "_shapeDrawingController");
                            if (ShapeObjectIvar(active, "_detectedShape") == shape)
                                UpdatePreview(session, current, shape, paths);
                        } @catch (NSException *error) { EndPreview(session, YES); }
                    });
                }
            } @catch (NSException *error) { EndPreview(session, YES); }
        }
        return result;
    } @catch (NSException *exception) { return nil; }
}

static void ShapeDetected(id view, SEL cmd, id controller, BOOL fast) {
    VLiveShapeSession *session = ShapeSession(view);
    // Passive observation for the persistent pane. Leave Apple's animation
    // and paths untouched when there is no editor capture handler.
    if (session.enabled) session.recognizedContact = YES;
    void (^handler)(void) = session.handler;
    originalDetected(view, cmd, controller, fast);
    if (!handler || !session.enabled || session.handler != handler) return;
    NSData *result = DetectedInk(view, controller, session);
    if (!session.enabled || session.handler != handler) return;
    session.result = result;
    if (session.result) handler();
}

static void ShapeCancelled(id view, SEL cmd, id controller) {
    VLiveShapeSession *session = ShapeSession(view);
    session.recognizedContact = NO;
    session.result = nil;
    EndPreview(session, YES);
    originalCancelled(view, cmd, controller);
}

// Avoid replacing a superclass method if a future SDK moves the implementation.
static Method ShapeMethod(Class cls, SEL sel, const char *abi) {
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) return NULL;
    NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(method)];
    if (!sig || sig.numberOfArguments + 1 != strlen(abi)) return NULL;
    for (NSUInteger i = 0; abi[i]; i++) {
        const char *type = i ? [sig getArgumentTypeAtIndex:i - 1] : sig.methodReturnType;
        if (!type || (*type != abi[i] && !(abi[i] == 'B' && *type == 'c'))) return NULL;
    }
    return method;
}

static void InstallShapeMethod(Class cls, Method method, IMP replacement) {
    if (!class_addMethod(cls, method_getName(method), replacement, method_getTypeEncoding(method)))
        method_setImplementation(method, replacement);
}

static NSString *InstallShapeRecognition(void) {
    Class cls = NSClassFromString(@"PKTiledCanvasView");
    if (!cls) return @"missing PKTiledCanvasView";
    Method enabled = ShapeMethod(cls, NSSelectorFromString(@"_isShapeRecognitionEnabled"), "B@:");
    Method detected = ShapeMethod(cls, NSSelectorFromString(@"shapeDrawingControllerShapeGestureDetected:isFastGesture:"), "v@:@B");
    Method cancelled = ShapeMethod(cls, NSSelectorFromString(@"shapeDrawingControllerShapeDetectionCancelled:"), "v@:@");
    if (!enabled) return @"recognition switch unavailable";
    if (!detected || !cancelled) return @"detection callbacks unavailable";
    originalEnabled = (BOOL (*)(id, SEL))method_getImplementation(enabled);
    originalDetected = (void (*)(id, SEL, id, BOOL))method_getImplementation(detected);
    InstallShapeMethod(cls, detected, (IMP)ShapeDetected);
    originalCancelled = (void (*)(id, SEL, id))method_getImplementation(cancelled);
    InstallShapeMethod(cls, cancelled, (IMP)ShapeCancelled);
    InstallShapeMethod(cls, enabled, (IMP)ShapeEnabled);
    return @"ready";
}

void VeritasConfigureSnap(UIView *canvas, BOOL enabled) {
    if (!NSThread.isMainThread) return;
    VLiveShapeSession *session = objc_getAssociatedObject(canvas, &liveShapeKey);
    if (!enabled && !session) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ InstallShapeRecognition(); });
    if (!originalEnabled) return;
    if (!session) {
        session = [VLiveShapeSession new];
        objc_setAssociatedObject(canvas, &liveShapeKey, session, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        // The inner view may still be detached during initial configuration.
        // Later replacements resolve through their owning PKCanvasView.
        @try {
            id inner = InnerCanvas(canvas);
            if ([inner isKindOfClass:NSClassFromString(@"PKTiledCanvasView")])
                objc_setAssociatedObject(inner, &liveShapeKey, session, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } @catch (NSException *error) {
            // Superview lookup remains available.
        }
    }
    session.enabled = enabled;
    if (!enabled) VeritasArmSnap(canvas, nil);
}

void VeritasArmSnap(UIView *canvas, void (^detected)(void)) {
    VLiveShapeSession *session = objc_getAssociatedObject(canvas, &liveShapeKey);
    session.result = nil;
    EndPreview(session, detected != nil);
    session.handler = detected;
}

BOOL VeritasConsumeSnap(UIView *canvas) {
    VLiveShapeSession *session = objc_getAssociatedObject(canvas, &liveShapeKey);
    BOOL recognized = session.enabled && session.recognizedContact;
    session.recognizedContact = NO;
    return recognized;
}

BOOL VeritasSnapEnabled(UIView *canvas) {
    VLiveShapeSession *session = objc_getAssociatedObject(canvas, &liveShapeKey);
    return session.enabled;
}

BOOL VeritasSnapArmed(UIView *canvas) {
    VLiveShapeSession *session = ShapeSession(canvas);
    return session.enabled && session.handler != nil;
}

BOOL VeritasPreviewAdvanced(UIView *canvas) {
    VLiveShapeSession *session = objc_getAssociatedObject(canvas, &liveShapeKey);
    return session.animation != nil;
}

NSData *VeritasDetectedInk(UIView *canvas) {
    VLiveShapeSession *session = objc_getAssociatedObject(canvas, &liveShapeKey);
    return session.result;
}

// 973, 0x9a98c. Both additional point channels have a double ABI.
// Use distinct selectors so threshold also survives on systems without jitter.
@protocol VTexturePoint <NSObject>
- (double)threshold;
- (double)lateralJitter;
- (instancetype)initWithLocation:(CGPoint)location timeOffset:(double)time size:(CGSize)size
                         opacity:(double)opacity force:(double)force azimuth:(double)azimuth
                        altitude:(double)altitude secondaryScale:(double)scale threshold:(double)threshold;
- (instancetype)initWithLocation:(CGPoint)location timeOffset:(double)time size:(CGSize)size
                         opacity:(double)opacity force:(double)force azimuth:(double)azimuth
                        altitude:(double)altitude secondaryScale:(double)scale threshold:(double)threshold
                   lateralJitter:(double)jitter;
@end

static BOOL TextureInitializer(Class cls, BOOL jitter) {
    SEL selector = jitter
        ? @selector(initWithLocation:timeOffset:size:opacity:force:azimuth:altitude:secondaryScale:threshold:lateralJitter:)
        : @selector(initWithLocation:timeOffset:size:opacity:force:azimuth:altitude:secondaryScale:threshold:);
    NSMethodSignature *sig = [cls instanceMethodSignatureForSelector:selector];
    if (sig.numberOfArguments != (jitter ? 12 : 11) || *sig.methodReturnType != '@' ||
        strcmp([sig getArgumentTypeAtIndex:2], @encode(CGPoint)) ||
        strcmp([sig getArgumentTypeAtIndex:4], @encode(CGSize))) return NO;
    for (NSUInteger i = 3; i < sig.numberOfArguments; ++i)
        if (i != 4 && *[sig getArgumentTypeAtIndex:i] != 'd') return NO;
    return YES;
}

NSData *VeritasTexturePath(NSData *archive, NSInteger component, const CGPoint *points,
                           NSInteger count, CGFloat ratio, CGFloat rotation, double duration) {
    if (!points || count < 2 || component < 0 || !isfinite(ratio) || ratio <= 0 ||
        !isfinite(rotation) || !isfinite(duration) || duration <= 0) return nil;
    @try {
        Class cls = PKStrokePoint.class;
        if (!ShapeMethod(cls, @selector(threshold), "d@:") ||
            !ShapeMethod(cls, @selector(secondaryScale), "d@:")) return nil;
        BOOL jitter = ShapeMethod(cls, @selector(lateralJitter), "d@:") && TextureInitializer(cls, YES);
        if (!jitter && !TextureInitializer(cls, NO)) return nil;
        PKDrawing *drawing = [[PKDrawing alloc] initWithData:archive error:NULL];
        if ((NSUInteger)component >= drawing.strokes.count) return nil;
        PKStroke *source = drawing.strokes[component];
        PKStrokePath *path = source.path;
        if (path.count < 2) return nil;
        NSMutableArray *controls = [NSMutableArray arrayWithCapacity:count];
        for (NSInteger i = 0; i < count; ++i) {
            double fraction = (double)i / (count - 1);
            PKStrokePoint *p = [path interpolatedPointAt:fraction * (path.count - 1)];
            id<VTexturePoint> sample = (id<VTexturePoint>)p;
            double threshold = [sample threshold];
            double lateral = jitter ? [sample lateralJitter] : 0;
            if (!isfinite(threshold) || !isfinite(lateral)) return nil;
            CGSize size = CGSizeMake(p.size.width * ratio, p.size.height * ratio);
            id<VTexturePoint> raw = (id<VTexturePoint>)[PKStrokePoint alloc];
            id point = jitter
                ? [raw initWithLocation:points[i] timeOffset:fraction * duration size:size
                                opacity:p.opacity force:p.force azimuth:p.azimuth + rotation
                               altitude:p.altitude secondaryScale:p.secondaryScale threshold:threshold
                          lateralJitter:lateral]
                : [raw initWithLocation:points[i] timeOffset:fraction * duration size:size
                                opacity:p.opacity force:p.force azimuth:p.azimuth + rotation
                               altitude:p.altitude secondaryScale:p.secondaryScale threshold:threshold];
            if (!point) return nil;
            [controls addObject:point];
        }
        PKStrokePath *replacement = [[PKStrokePath alloc] initWithControlPoints:controls creationDate:path.creationDate];
        PKStroke *carrier = [[PKStroke alloc] initWithInk:source.ink strokePath:replacement
                                                transform:CGAffineTransformIdentity mask:nil];
        return [[[PKDrawing alloc] initWithStrokes:@[carrier]] dataRepresentation];
    } @catch (NSException *error) { return nil; }
}
