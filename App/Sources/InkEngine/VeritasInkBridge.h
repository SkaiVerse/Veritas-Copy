#import <UIKit/UIKit.h>

// Main thread only. Return NO if any requested native adjustment was unavailable.
BOOL VeritasApplyNativeInk(UIView * _Nonnull canvas, NSInteger smoothingStep,
                           NSInteger pressureStep, BOOL flattenSpeed, BOOL pencil);

// A single generated PKStroke in a PencilKit archive, or nil if unavailable.
NSData * _Nullable VeritasGenerateGeometryInk(NSString * _Nonnull kind, UIColor * _Nonnull color,
                                             CGFloat width, const CGPoint * _Nonnull points,
                                             NSInteger count);
