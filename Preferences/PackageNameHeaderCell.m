#import "PackageNameHeaderCell.h"
#import "SPBRootListController.h"

static const CGFloat kIconSize = 62;
enum { kBars = 15 };
// the height of the bars on each side, starting at the icon
static const CGFloat kNoise[kBars] = { 26, 38, 18, 44, 14, 24, 32, 14, 20, 36, 12, 28, 18, 34, 16 };
static const CGFloat kQuiet[kBars] = { 13, 11, 9, 7, 5, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4 };
// the bars in the icon: position and height, on its original size of 87
static const CGFloat kIconBars[][2] = { { 13.5, 5 }, { 21, 29 }, { 28, 47 }, { 36, 28 }, { 43.5, 13 }, { 51, 7 }, { 59, 11 }, { 66, 5 }, { 73.5, 5 } };

static CALayer *makeBar(CALayer *parent, UIColor *color, CGFloat width, CGFloat height) {
	CALayer *bar = [CALayer layer];
	bar.backgroundColor = color.CGColor;
	bar.bounds = CGRectMake(0, 0, width, height);
	bar.cornerRadius = width / 2;
	[parent addSublayer:bar];
	return bar;
}

@implementation PackageNameHeaderCell {
	UIView *_above;
	CAGradientLayer *_background;
	CAGradientLayer *_icon;
	NSMutableArray<CALayer *> *_noise;
	NSMutableArray<CALayer *> *_result;
	UILabel *_title;
	UILabel *_subtitle;
}

- (instancetype)initWithSpecifier:(PSSpecifier *)specifier {
	self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil specifier:specifier];

	if (self) {
		self.backgroundColor = [UIColor clearColor];
		self.clipsToBounds = NO;

		// continues the navigation bar when the page is pulled down
		_above = [[UIView alloc] init];
		_above.backgroundColor = SPBBarColor;
		[self addSubview:_above];

		_background = [CAGradientLayer layer];
		_background.colors = @[ (id)SPBBarColor.CGColor, (id)[UIColor colorWithRed:0.01f green:0.19f blue:0.24f alpha:1].CGColor, (id)[UIColor colorWithWhite:0 alpha:0].CGColor ];
		_background.locations = @[ @0, @0.45, @1 ];
		[self.layer addSublayer:_background];

		_noise = [NSMutableArray array];
		_result = [NSMutableArray array];
		for (int i = 0; i < kBars; i++) {
			for (NSMutableArray *side in @[ _noise, _result ]) {
				CALayer *bar = makeBar(self.layer, [UIColor whiteColor], 4, kNoise[i]);
				bar.opacity = 0.6f - i * 0.035f;
				[side addObject:bar];
			}
		}

		_icon = [CAGradientLayer layer];
		_icon.bounds = CGRectMake(0, 0, kIconSize, kIconSize);
		_icon.cornerRadius = 14;
		_icon.cornerCurve = kCACornerCurveContinuous;
		_icon.borderWidth = 0.5;
		_icon.borderColor = [UIColor colorWithWhite:1 alpha:0.2].CGColor;
		[self.layer addSublayer:_icon];
		CGFloat scale = kIconSize / 87;
		for (int i = 0; i < sizeof(kIconBars) / sizeof(kIconBars[0]); i++) {
			makeBar(_icon, [UIColor whiteColor], 4 * scale, kIconBars[i][1] * scale).position = CGPointMake(kIconBars[i][0] * scale, kIconSize / 2);
		}

		_title = [[UILabel alloc] init];
		_title.text = @"Sonitus";
		_title.font = [UIFont systemFontOfSize:28 weight:UIFontWeightBold];
		_title.textColor = [UIColor whiteColor];
		_subtitle = [[UILabel alloc] init];
		_subtitle.text = @"Noise control for your headphones";
		_subtitle.font = [UIFont systemFontOfSize:14];
		_subtitle.textColor = [UIColor colorWithWhite:0.92f alpha:0.7f];
		for (UILabel *label in @[ _title, _subtitle ]) {
			label.textAlignment = NSTextAlignmentCenter;
			[self addSubview:label];
		}

		PSListController *controller = specifier.target;
		[self showEnabled:[[controller readPreferenceValue:[controller specifierForID:@"Enabled"]] boolValue]];
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(enabledChanged:) name:SPBEnabledChanged object:nil];
	}
	return self;
}

- (CGFloat)preferredHeightForWidth:(CGFloat)width {
	return 150;
}

// iOS insets the table's sections and their headers, this one stays as wide as the table
- (CGRect)fullWidth:(CGRect)frame {
	frame.origin.y = 0;
	UIView *table = self.superview;
	while (table && ![table isKindOfClass:[UITableView class]]) {
		table = table.superview;
	}
	if (table) {
		frame.origin.x = -[self.superview convertPoint:CGPointZero toView:table].x;
		frame.size.width = table.bounds.size.width;
	}
	return frame;
}

- (void)setFrame:(CGRect)frame {
	[super setFrame:[self fullWidth:frame]];
}

- (void)layoutSubviews {
	[super layoutSubviews];

	// iOS 15 and 16 only set the frame before the header is in its place
	CGRect frame = [self fullWidth:self.frame];
	if (!CGRectEqualToRect(frame, self.frame)) {
		self.bounds = CGRectMake(0, 0, frame.size.width, frame.size.height);
		self.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
	}

	CGFloat width = self.bounds.size.width, middle = 6 + kIconSize / 2;
	_above.frame = CGRectMake(0, -1000, width, 1000);
	_title.frame = CGRectMake(0, 76, width, 34);
	_subtitle.frame = CGRectMake(0, 111, width, 18);

	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	_background.frame = self.bounds;
	_icon.position = CGPointMake(width / 2, middle);
	for (int i = 0; i < kBars; i++) {
		CGFloat distance = kIconSize / 2 + 20 + i * 9.6;
		_noise[i].position = CGPointMake(width / 2 - distance, middle);
		_result[i].position = CGPointMake(width / 2 + distance, middle);
	}
	[CATransaction commit];
}

- (void)enabledChanged:(NSNotification *)notification {
	[CATransaction begin];
	[CATransaction setAnimationDuration:0.5];
	[self showEnabled:[notification.object boolValue]];
	[CATransaction commit];
}

- (void)showEnabled:(BOOL)enabled {
	UIColor *color = enabled ? [UIColor colorWithRed:0.56f green:0.84f blue:0.92f alpha:1] : [UIColor colorWithWhite:0.6f alpha:1];
	for (int i = 0; i < kBars; i++) {
		_noise[i].backgroundColor = _result[i].backgroundColor = color.CGColor;
		_result[i].bounds = CGRectMake(0, 0, 4, enabled ? kQuiet[i] : kNoise[i]);
	}
	_icon.colors = enabled ? @[ (id)[UIColor colorWithRed:0.02f green:0.3f blue:0.38f alpha:1].CGColor, (id)[UIColor colorWithRed:0.01f green:0.08f blue:0.1f alpha:1].CGColor ]
		: @[ (id)[UIColor colorWithWhite:0.26f alpha:1].CGColor, (id)[UIColor colorWithWhite:0.08f alpha:1].CGColor ];
}

- (void)didMoveToWindow {
	[super didMoveToWindow];
	BOOL moving = self.window && !UIAccessibilityIsReduceMotionEnabled();
	for (int i = 0; i < kBars; i++) {
		CABasicAnimation *wave = [CABasicAnimation animationWithKeyPath:@"transform.scale.y"];
		wave.fromValue = @1;
		wave.toValue = @0.7;
		wave.duration = 1.2;
		wave.autoreverses = YES;
		wave.repeatCount = HUGE_VALF;
		wave.timeOffset = (kBars - i) * 0.35;
		wave.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
		wave.removedOnCompletion = NO; // keeps going after the app was in the background
		for (CALayer *bar in @[ _noise[i], _result[i] ]) {
			moving ? [bar addAnimation:wave forKey:@"wave"] : [bar removeAnimationForKey:@"wave"];
		}
	}
}

@end
