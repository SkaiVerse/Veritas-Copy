#import <UIKit/UIKit.h>

// Main thread only. Return NO if any requested native adjustment was unavailable.
BOOL VeritasApplyNativeInk(UIView * _Nonnull canvas, NSInteger smoothingStep,
                           NSInteger pressureStep, BOOL flattenSpeed, BOOL pencil);
