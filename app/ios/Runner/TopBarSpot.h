#import <UIKit/UIKit.h>

/// What a bar of this height at the top edge of the view has to keep free, or zero with [known] NO where iOS doesn't say.
UIEdgeInsets TopBarInsets(UIView *view, CGFloat height, BOOL *known);
