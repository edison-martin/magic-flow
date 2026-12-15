// scaleScroll (Settings.m) must scale all three scroll distances; CGEvent may recompute one field from another.
#import <ApplicationServices/ApplicationServices.h>
#include <assert.h>
#include <math.h>
#include <stdio.h>
void scaleScroll(CGEventRef event, double k);
int main(void) {
    for (int unit = 0; unit < 2; unit++) {
        CGEventRef e = CGEventCreateScrollWheelEvent(NULL, unit ? kCGScrollEventUnitPixel : kCGScrollEventUnitLine, 2, 3, -2);
        int64_t l = CGEventGetIntegerValueField(e, kCGScrollWheelEventDeltaAxis1);
        double f = CGEventGetDoubleValueField(e, kCGScrollWheelEventFixedPtDeltaAxis1);
        double p = CGEventGetDoubleValueField(e, kCGScrollWheelEventPointDeltaAxis2);
        scaleScroll(e, 5);
        int64_t l2 = CGEventGetIntegerValueField(e, kCGScrollWheelEventDeltaAxis1);
        double f2 = CGEventGetDoubleValueField(e, kCGScrollWheelEventFixedPtDeltaAxis1);
        double p2 = CGEventGetDoubleValueField(e, kCGScrollWheelEventPointDeltaAxis2);
        printf("%s: line %lld->%lld fixed %.2f->%.2f point %.2f->%.2f\n", unit ? "pixel" : "line", l, l2, f, f2, p, p2);
        assert(l2 == l * 5 && fabs(f2 - f * 5) < 0.01 && fabs(p2 - p * 5) < 0.01);
        CFRelease(e);
    }
    puts("PASS  scroll speed x5");
}
