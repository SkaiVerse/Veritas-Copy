#import "VeritasInkBridge.h"
#import <PencilKit/PencilKit.h>
#import <objc/runtime.h>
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
