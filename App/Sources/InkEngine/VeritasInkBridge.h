#import <UIKit/UIKit.h>

// Main thread only. Return NO if any requested native adjustment was unavailable.
BOOL VeritasApplyNativeInk(UIView * _Nonnull canvas, NSInteger smoothingStep,
                           NSInteger pressureStep, BOOL flattenSpeed, BOOL pencil);

// A single generated PKStroke in a PencilKit archive, or nil if unavailable.
NSData * _Nullable VeritasGenerateGeometryInk(NSString * _Nonnull kind, UIColor * _Nonnull color,
                                             CGFloat width, const CGPoint * _Nonnull points,
                                             NSInteger count);

// Only armed Pencil contacts participate. Only the active native preview may be advanced.
void VeritasConfigureSnap(UIView * _Nonnull canvas, BOOL enabled);
BOOL VeritasSnapEnabled(UIView * _Nonnull canvas);
BOOL VeritasConsumeSnap(UIView * _Nonnull canvas);
void VeritasArmSnap(UIView * _Nonnull canvas, void (^ _Nullable detected)(void));
BOOL VeritasSnapArmed(UIView * _Nonnull canvas);
BOOL VeritasPreviewAdvanced(UIView * _Nonnull canvas);
NSData * _Nullable VeritasDetectedInk(UIView * _Nonnull canvas);

// Returns one stroke as a carrier for its texture-preserving path.
NSData * _Nullable VeritasTexturePath(NSData * _Nonnull archive, NSInteger component,
                                      const CGPoint * _Nonnull points, NSInteger count,
                                      CGFloat ratio, CGFloat rotation, double duration);
