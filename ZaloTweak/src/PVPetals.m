// SPDX-License-Identifier: GPL-3.0-or-later
// Peach petals on the wind, apricot ones, or both with one in five apricot: eight shapes, three distances, each swinging from side to side and
// turning over in the air as it does. For New Year, Tet, or all year for who wants it.
#import "PVArt.h"

static double between(double low, double high) { return low + (high - low) * arc4random_uniform(10001) / 10000.; }

double PVPetalsFall(UIView *view, BOOL dao, BOOL mai) {
    if (!dao && !mai) return 0;
    NSMutableArray<UIImage *> *kinds = [NSMutableArray array];
    for (int i = 1; i <= 8; i++) { UIImage *one = PVArt([NSString stringWithFormat:@"petal_%d",i]); if (one) [kinds addObject:one]; }
    if (kinds.count < 8) return 0;
    CATransform3D deep = CATransform3DIdentity; deep.m34 = -1 / 420.;
    view.layer.sublayerTransform = deep;
    CGSize screen = view.bounds.size;
    CFTimeInterval now = [view.layer convertTime:CACurrentMediaTime() fromLayer:nil];
    double wind = arc4random_uniform(2) ? 1 : -1, last = 0;     // one wind for all of them
    for (int i = 0; i < 48; i++) {
        int far = i % 6 < 2 ? 0 : i % 6 < 5 ? 1 : 2;           // far off, in the middle, close by
        BOOL whole = i % 13 == 6, yellow = !mai ? NO : !dao ? YES : whole ? i % 2 : i % 5 == 3;   // a whole blossom now and then; the apricot ones
        CGFloat side = far == 0 ? between(11,16) : far == 1 ? between(21,29) : between(33,42);
        if (whole) side *= 1.15;
        double time = far == 0 ? between(9.5,12) : far == 1 ? between(7.5,9.5) : between(6,7.5), wait = i < 14 ? between(0,1.5) : between(1,7);
        double drift = wind * screen.width * between(.18,.5), swing = between(12,30) * (far + 1) * .6, beat = between(1.6,2.8), phase = between(0,2 * M_PI);
        double from = between(-.1,1.1) * screen.width - drift * .5, tilt = between(.45,.9);
        enum { steps = 28 };
        NSMutableArray *places = [NSMutableArray arrayWithCapacity:steps + 1], *leans = [NSMutableArray arrayWithCapacity:steps + 1];
        for (int s = 0; s <= steps; s++) {
            double t = (double)s / steps, a = 2 * M_PI * beat * t + phase;
            // It hangs a little at the end of each swing and drops faster through the middle.
            double x = from + drift * (t + .35 * t * t) + swing * sin(a), y = -44 + (screen.height + 88) * (t - sin(2 * a) * .012 * (1 - t) * t * 4);
            [places addObject:[NSValue valueWithCGPoint:CGPointMake(x,y)]];
            [leans addObject:@(tilt * cos(a) + wind * t * 2.2)];
        }
        CALayer *one = [CALayer layer];
        one.contents = (id)kinds[whole ? (yellow ? 7 : 4) : yellow ? 5 + arc4random_uniform(2) : arc4random_uniform(4)].CGImage;
        one.minificationFilter = kCAFilterTrilinear; one.contentsGravity = kCAGravityResizeAspect;
        one.bounds = CGRectMake(0,0,side,side); one.opacity = 0; one.zPosition = far * 4;
        [view.layer addSublayer:one];
        CAKeyframeAnimation *fall = [CAKeyframeAnimation animationWithKeyPath:@"position"], *lean = [CAKeyframeAnimation animationWithKeyPath:@"transform.rotation.z"], *see = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        fall.values = places; fall.calculationMode = kCAAnimationCubic;
        lean.values = leans; lean.calculationMode = kCAAnimationCubic;
        double clear = far == 0 ? .6 : .97;
        see.values = @[@0,@(clear),@(clear),@0]; see.keyTimes = @[@0,@.06,@.86,@1];
        // Most rock to and fro; one in four goes right over. All of them doing it left mostly edges to see.
        BOOL rolls = !whole && i % 4 == 1;
        CABasicAnimation *over = [CABasicAnimation animationWithKeyPath:@"transform.rotation.x"], *round = [CABasicAnimation animationWithKeyPath:@"transform.rotation.y"];
        double much = between(.55,1);
        over.fromValue = @(-much); over.toValue = @(rolls ? much + 2 * M_PI : much);
        round.fromValue = @(between(.2,.7)); round.toValue = @(-between(.2,.7));
        if (!rolls) { over.duration = between(1.3,2.4); over.autoreverses = YES; over.repeatCount = HUGE_VALF; over.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; }
        round.duration = between(1.8,3.2); round.autoreverses = YES; round.repeatCount = HUGE_VALF; round.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        CAAnimationGroup *all = [CAAnimationGroup animation];
        all.animations = @[fall,lean,over,round,see];
        all.duration = time; all.beginTime = now + wait;
        if (@available(iOS 15.0, *)) all.preferredFrameRateRange = CAFrameRateRangeMake(30,60,60);
        [one addAnimation:all forKey:@"fall"];
        last = MAX(last,wait + time);
    }
    return last;
}
