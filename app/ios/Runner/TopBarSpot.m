#import "TopBarSpot.h"

/// New in iOS 27.1. Declared here so the app builds with an older Xcode too. It is only called where it is there.
API_AVAILABLE(ios(26.0))
@protocol BarRegions
+ (UIViewLayoutRegion *)layoutRegionForBarOnEdge:(UIRectEdge)edge extent:(CGFloat)extent;
@end

UIEdgeInsets TopBarInsets(UIView *view, CGFloat height, BOOL *known) {
  *known = NO;
  if (@available(iOS 27.1, *)) {
    if ([UIViewLayoutRegion respondsToSelector:@selector(layoutRegionForBarOnEdge:extent:)]) {
      *known = YES;
      Class<BarRegions> regions = (Class<BarRegions>)UIViewLayoutRegion.class;
      return [view edgeInsetsForLayoutRegion:[regions layoutRegionForBarOnEdge:UIRectEdgeTop extent:height]];
    }
  }
  return UIEdgeInsetsZero;
}
