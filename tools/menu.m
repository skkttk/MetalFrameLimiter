// SPDX-License-Identifier: GPL-3.0-only
#import <Cocoa/Cocoa.h>
#import <dispatch/dispatch.h>

#include <errno.h>
#include <math.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "mfl_paths.h"
#import "mfl_control.h"

static const CGFloat MFLPanelWidth = 430.0;
static const CGFloat MFLContentWidth = 406.0;

static BOOL MFLProcessAlive(pid_t pid) {
    if (pid <= 0) {
        return NO;
    }
    if (kill(pid, 0) == 0) {
        return YES;
    }
    return errno == EPERM;
}

static BOOL MFLValuesMatch(double first, double second) {
    return fabs(first - second) < 0.01;
}

static double MFLParseValueFor(NSString *text, NSString *key) {
    NSRange range = [text rangeOfString:key];
    if (range.location == NSNotFound) {
        return -1.0;
    }
    const char *start = text.UTF8String + range.location + range.length;
    return strtod(start, NULL);
}

@interface MFLMenuDelegate
    : NSObject <NSApplicationDelegate, NSTextFieldDelegate, NSPopoverDelegate>
@property(nonatomic, strong) NSStatusItem *statusItem;
@property(nonatomic, strong) NSPopover *popover;
@property(nonatomic, strong) NSButton *toggleButton;
@property(nonatomic, strong) NSTextField *statusLabel;
@property(nonatomic, strong) NSTextField *connectionLabel;
@property(nonatomic, strong) NSButton *quitButton;
@property(nonatomic, strong) NSButton *restoreButton;

@property(nonatomic, strong) NSTextField *targetValueField;
@property(nonatomic, strong) NSArray<NSButton *> *targetAdjustmentButtons;
@property(nonatomic, strong) NSArray<NSButton *> *presetButtons;

@property(nonatomic, strong) NSTextField *keyboardLabel;
@property(nonatomic, strong) NSButton *keyboardRecordButton;
@property(nonatomic, strong) NSButton *keyboardShortcutEnabledCheckbox;
@property(nonatomic, strong) NSButton *keyboardPermissionButton;
@property(nonatomic) BOOL keyboardShortcutEnabled;
@property(nonatomic) BOOL keyboardPermissionWarning;
@property(nonatomic) NSUInteger keyboardCaptureGeneration;
@property(nonatomic, strong) NSButton *keyboardClearButton;
@property(nonatomic, strong) NSTextField *gamepadLabel;
@property(nonatomic, strong) NSButton *gamepadShortcutEnabledCheckbox;
@property(nonatomic, strong) NSButton *gamepadRecordButton;
@property(nonatomic, strong) NSButton *gamepadClearButton;

@property(nonatomic, strong) NSPopUpButton *behaviorPopup;
@property(nonatomic, strong) NSStackView *maxDurationGroup;
@property(nonatomic, strong) NSTextField *maxDurationValueField;
@property(nonatomic, strong) NSArray<NSButton *> *maxDurationButtons;
@property(nonatomic, strong) NSButton *longHoldCheckbox;
@property(nonatomic, strong) NSStackView *longDurationGroup;
@property(nonatomic, strong) NSTextField *longDurationValueField;
@property(nonatomic, strong) NSArray<NSButton *> *longDurationButtons;

@property(nonatomic) dispatch_source_t gameExitSource;
@property(nonatomic) dispatch_source_t exitFallbackTimer;
@property(nonatomic) id fieldClickMonitor;

@property(nonatomic) double targetFPS;
@property(nonatomic) double selectedFPS;
@property(nonatomic) double maxDurationMS;
@property(nonatomic) double longDurationMS;
@property(nonatomic) NSInteger behaviorMode;
@property(nonatomic) BOOL longHoldEnabled;
@property(nonatomic) BOOL gamepadCapturing;
@property(nonatomic) BOOL keyboardCapturing;
@property(nonatomic, strong) id keyboardCaptureMonitor;
@property(nonatomic) BOOL gamepadShortcutEnabled;
@property(nonatomic) BOOL diagnosticsEnabled;
@property(nonatomic) BOOL diagnosticsConfigPending;
@property(nonatomic) BOOL pendingDiagnostics;
@property(nonatomic) NSTimeInterval diagnosticsPendingDeadline;
@property(nonatomic, strong) NSButton *diagnosticsCheckbox;
@property(nonatomic, strong) NSButton *diagnosticsOpenButton;
@property(nonatomic, strong) MFLControlClient *controlClient;
@property(nonatomic) BOOL controlConnected;
@property(nonatomic) BOOL controlFallbackTried;
@property(nonatomic) uint64_t controlSeq;
@property(nonatomic) uint64_t pendingCommandSeq;
@property(nonatomic) uint64_t lastAppliedSeq;
@property(nonatomic) BOOL requestStateOnConnect;
@property(nonatomic, strong) NSDictionary *pendingCommand;
@property(nonatomic, strong) id<NSObject> activity;
@property(nonatomic) BOOL gameLoaded;
@property(nonatomic) pid_t gamePID;
@property(nonatomic) pid_t autoExitPID;
@property(nonatomic) pid_t watchedPID;
@property(nonatomic) BOOL hasSeenGame;
@property(nonatomic, weak) NSTextField *editingConfigField;
@property(nonatomic) BOOL committingConfigField;
@property(nonatomic) BOOL targetConfigPending;
@property(nonatomic) double pendingTargetFPS;
@property(nonatomic) double pendingSelectedFPS;
@property(nonatomic) NSTimeInterval targetPendingDeadline;
@property(nonatomic) BOOL behaviorConfigPending;
@property(nonatomic) NSInteger pendingBehaviorMode;
@property(nonatomic) double pendingMaxDurationMS;
@property(nonatomic) double pendingLongDurationMS;
@property(nonatomic) BOOL pendingLongHoldEnabled;
@property(nonatomic) NSTimeInterval behaviorPendingDeadline;
@property(nonatomic) BOOL captureConfigPending;
@property(nonatomic) BOOL pendingGamepadCapturing;
@property(nonatomic) BOOL pendingKeyboardCapturing;
@property(nonatomic) NSTimeInterval capturePendingDeadline;
@property(nonatomic) BOOL shortcutConfigPending;
@property(nonatomic, copy) NSString *pendingKeyboardShortcut;
@property(nonatomic, copy) NSString *pendingGamepadShortcut;
@property(nonatomic) NSTimeInterval shortcutPendingDeadline;
@property(nonatomic) BOOL shortcutListenerConfigPending;
@property(nonatomic) BOOL pendingGamepadShortcutEnabled;
@property(nonatomic) NSTimeInterval shortcutListenerPendingDeadline;
@end

@implementation MFLMenuDelegate

- (NSTextField *)label:(NSString *)text bold:(BOOL)bold {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = bold
        ? [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold]
        : [NSFont systemFontOfSize:12];
    label.lineBreakMode = NSLineBreakByWordWrapping;
    label.maximumNumberOfLines = 0;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    return label;
}

- (NSButton *)button:(NSString *)title
              action:(SEL)action
                 tag:(NSInteger)tag {
    NSButton *button = [NSButton buttonWithTitle:title
                                          target:self
                                          action:action];
    button.bezelStyle = NSBezelStyleRounded;
    button.controlSize = NSControlSizeSmall;
    button.tag = tag;
    return button;
}

- (NSStackView *)horizontalRow:(NSArray<NSView *> *)views {
    NSStackView *row = [NSStackView stackViewWithViews:views];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 7;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    return row;
}

- (NSStackView *)adjustmentRowWithValueField:(NSTextField *)field
                                     buttons:(NSArray<NSButton *> *)buttons {
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:field];
    [views addObjectsFromArray:buttons];
    return [self horizontalRow:views];
}

- (NSBox *)separator {
    NSBox *box = [[NSBox alloc] init];
    box.boxType = NSBoxSeparator;
    box.translatesAutoresizingMaskIntoConstraints = NO;
    [box.widthAnchor constraintEqualToConstant:MFLContentWidth].active = YES;
    return box;
}

- (NSPopUpButton *)popupWithTitles:(NSArray<NSString *> *)titles
                             tags:(NSArray<NSNumber *> *)tags
                           action:(SEL)action {
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect
                                                       pullsDown:NO];
    popup.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSUInteger index = 0; index < titles.count; index++) {
        [popup addItemWithTitle:titles[index]];
        popup.lastItem.tag = tags[index].integerValue;
    }
    popup.target = self;
    popup.action = action;
    popup.controlSize = NSControlSizeSmall;
    return popup;
}

- (NSTextField *)valueFieldWithAction:(SEL)action {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    field.bezeled = YES;
    field.bezelStyle = NSTextFieldRoundedBezel;
    field.drawsBackground = YES;
    field.alignment = NSTextAlignmentRight;
    field.font = [NSFont monospacedDigitSystemFontOfSize:12
                                                  weight:
                                                      NSFontWeightRegular];
    field.target = self;
    field.action = action;
    field.delegate = self;
    [field.widthAnchor constraintEqualToConstant:74].active = YES;
    return field;
}

- (NSArray<NSButton *> *)adjustmentButtonsWithDeltas:
    (NSArray<NSNumber *> *)deltas
                                              action:(SEL)action {
    NSMutableArray<NSButton *> *buttons = [NSMutableArray array];
    for (NSNumber *delta in deltas) {
        NSButton *button = [self button:
            [NSString stringWithFormat:@"%+ld", delta.longValue]
            action:action
            tag:delta.integerValue];
        button.translatesAutoresizingMaskIntoConstraints = NO;
        [button.widthAnchor constraintEqualToConstant:58].active = YES;
        [buttons addObject:button];
    }
    return buttons;
}

- (NSStackView *)adjustmentGroupWithTitle:(NSString *)title
                               valueField:(NSTextField *)field
                                  buttons:(NSArray<NSButton *> *)buttons {
    NSTextField *label = [self label:title bold:NO];
    [label.widthAnchor constraintEqualToConstant:MFLContentWidth].active = YES;
    NSStackView *row = [self adjustmentRowWithValueField:field
                                                buttons:buttons];
    NSStackView *group = [NSStackView stackViewWithViews:@[label, row]];
    group.orientation = NSUserInterfaceLayoutOrientationVertical;
    group.alignment = NSLayoutAttributeLeading;
    group.spacing = 4;
    group.translatesAutoresizingMaskIntoConstraints = NO;
    return group;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
    for (NSUInteger index = 1; index < arguments.count; index++) {
        if ([arguments[index] isEqualToString:@"--auto-exit"] &&
            index + 1 < arguments.count) {
            self.autoExitPID =
                (pid_t)strtol(arguments[index + 1].UTF8String, NULL, 10);
            self.gamePID = self.autoExitPID;
            self.hasSeenGame = MFLProcessAlive(self.autoExitPID);
            break;
        }
    }

    self.targetFPS = 0.0;
    _selectedFPS = 10.0;
    _maxDurationMS = 200.0;
    _longDurationMS = 200.0;
    self.behaviorMode = 0;
    self.longHoldEnabled = YES;
    self.keyboardShortcutEnabled = NO;
    self.gamepadShortcutEnabled = NO;

    self.statusItem = [[NSStatusBar systemStatusBar]
        statusItemWithLength:NSVariableStatusItemLength];
    self.statusItem.button.title = @"MFL";
    self.statusItem.button.toolTip = @"Metal Frame Limiter";
    self.statusItem.button.target = self;
    self.statusItem.button.action = @selector(togglePopover:);

    [self buildPopover];
    self.popover.delegate = self;

    if (self.gamePID > 0 && MFLProcessAlive(self.gamePID)) {
        [self watchGameProcess:self.gamePID];
    }
    [self updateInterface];
}

- (void)buildPopover {
    NSView *contentView = [[NSView alloc]
        initWithFrame:NSMakeRect(0, 0, MFLPanelWidth, 620)];
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 7;
    stack.edgeInsets = NSEdgeInsetsMake(12, 12, 12, 12);
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [contentView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor
            constraintEqualToAnchor:contentView.leadingAnchor],
        [stack.trailingAnchor
            constraintEqualToAnchor:contentView.trailingAnchor],
        [stack.topAnchor
            constraintEqualToAnchor:contentView.topAnchor]
    ]];

    self.toggleButton = [self button:@"启用限帧"
                              action:@selector(toggleLimit:)
                                 tag:0];
    self.toggleButton.controlSize = NSControlSizeRegular;
    self.toggleButton.font = [NSFont systemFontOfSize:14
                                              weight:NSFontWeightSemibold];
    self.toggleButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.toggleButton.widthAnchor
        constraintEqualToConstant:MFLContentWidth].active = YES;
    [stack addArrangedSubview:self.toggleButton];

    self.connectionLabel = [self label:@"游戏插件未连接" bold:NO];
    self.connectionLabel.textColor = NSColor.secondaryLabelColor;
    [self.connectionLabel.widthAnchor
        constraintEqualToConstant:MFLContentWidth].active = YES;
    [stack addArrangedSubview:self.connectionLabel];

    self.statusLabel = [self label:@"当前未连接，目标 --" bold:NO];
    [self.statusLabel.widthAnchor
        constraintEqualToConstant:MFLContentWidth].active = YES;
    [stack addArrangedSubview:self.statusLabel];
    [stack addArrangedSubview:[self separator]];
    NSTextField *targetHeader = [self label:@"帧率目标" bold:YES];
    [stack addArrangedSubview:targetHeader];
    self.targetValueField =
        [self valueFieldWithAction:@selector(targetFieldChanged:)];
    self.targetAdjustmentButtons = [self
        adjustmentButtonsWithDeltas:@[@(-10), @(-1), @1, @10]
                            action:@selector(adjustTarget:)];
    NSStackView *targetRow = [self
        adjustmentRowWithValueField:self.targetValueField
                            buttons:self.targetAdjustmentButtons];
    [stack addArrangedSubview:targetRow];
    [stack setCustomSpacing:11 afterView:targetRow];

    NSTextField *presetHint =
        [self label:@"快捷预设" bold:NO];
    presetHint.textColor = NSColor.secondaryLabelColor;
    [stack addArrangedSubview:presetHint];
    [stack setCustomSpacing:5 afterView:presetHint];

    NSMutableArray<NSButton *> *presetButtons = [NSMutableArray array];
    NSMutableArray<NSView *> *presetViews = [NSMutableArray array];
    NSArray<NSArray *> *presetDefinitions = @[
        @[@10, @"10 FPS：低帧与宏测试"],
        @[@20, @"20 FPS：低帧目标"],
        @[@30, @"30 FPS：低帧目标"],
        @[@60, @"60 FPS：常规目标"],
        @[@120, @"120 FPS：高帧目标"]
    ];
    for (NSArray *definition in presetDefinitions) {
        NSNumber *fps = definition[0];
        NSButton *button = [self button:
            [NSString stringWithFormat:@"%@ FPS", fps]
            action:@selector(selectPresetTarget:)
            tag:fps.integerValue];
        button.toolTip = definition[1];
        [button setButtonType:NSButtonTypeToggle];
        [button.widthAnchor constraintEqualToConstant:76].active = YES;
        [presetButtons addObject:button];
        [presetViews addObject:button];
    }
    self.presetButtons = presetButtons;
    NSStackView *presetRow =
        [NSStackView stackViewWithViews:presetViews];
    presetRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    presetRow.spacing = 5;
    presetRow.translatesAutoresizingMaskIntoConstraints = NO;
    [stack addArrangedSubview:presetRow];
    [stack addArrangedSubview:[self separator]];

    [stack addArrangedSubview:[self label:@"限帧快捷键" bold:YES]];

    self.keyboardLabel = [self label:@"键盘：未录入" bold:NO];
    self.keyboardShortcutEnabledCheckbox = [NSButton
        checkboxWithTitle:@"启用键盘快捷键：未录入"
                   target:self
                   action:@selector(toggleKeyboardShortcutEnabled:)];
    self.keyboardShortcutEnabledCheckbox.controlSize = NSControlSizeSmall;
    self.keyboardPermissionButton = [self button:@"→"
        action:@selector(openInputMonitoringSettings:)
           tag:0];
    self.keyboardPermissionButton.controlSize = NSControlSizeSmall;
    self.keyboardPermissionButton.hidden = YES;
    [self.keyboardPermissionButton.widthAnchor
        constraintEqualToConstant:24].active = YES;
    [stack addArrangedSubview:[self horizontalRow:@[
        self.keyboardShortcutEnabledCheckbox,
        self.keyboardPermissionButton
    ]]];
    self.keyboardRecordButton =
        [self button:@"录入"
               action:@selector(toggleKeyboardCapture:)
                  tag:0];
    self.keyboardClearButton =
        [self button:@"清除"
               action:@selector(clearKeyboardShortcut:)
                  tag:0];
    [self.keyboardRecordButton.widthAnchor
        constraintEqualToConstant:95].active = YES;
    [self.keyboardClearButton.widthAnchor
        constraintEqualToConstant:95].active = YES;
    [stack addArrangedSubview:[self horizontalRow:@[
        self.keyboardRecordButton,
        self.keyboardClearButton
    ]]];

    self.gamepadLabel = [self label:@"手柄：未录入" bold:NO];
    self.gamepadShortcutEnabledCheckbox = [NSButton
        checkboxWithTitle:@"启用手柄快捷键：未录入"
                   target:self
                   action:@selector(toggleGamepadShortcutEnabled:)];
    self.gamepadShortcutEnabledCheckbox.controlSize = NSControlSizeSmall;
    [stack addArrangedSubview:self.gamepadShortcutEnabledCheckbox];
    self.gamepadRecordButton =
        [self button:@"录入"
               action:@selector(toggleGamepadCapture:)
                  tag:0];
    self.gamepadClearButton =
        [self button:@"清除"
               action:@selector(clearGamepadShortcut:)
                  tag:0];
    [self.gamepadRecordButton.widthAnchor
        constraintEqualToConstant:95].active = YES;
    [self.gamepadClearButton.widthAnchor
        constraintEqualToConstant:95].active = YES;
    [stack addArrangedSubview:[self horizontalRow:@[
        self.gamepadRecordButton,
        self.gamepadClearButton
    ]]];
    [stack addArrangedSubview:[self separator]];

    [stack addArrangedSubview:[self label:@"限帧快捷键按下行为" bold:YES]];
    self.behaviorPopup = [self popupWithTitles:@[
        @"按下启用并保持",
        @"按下启用并在松开时停用",
        @"按下启用并持续最多指定时长"
    ] tags:@[@0, @1, @2] action:@selector(selectBehaviorMode:)];
    [self.behaviorPopup.widthAnchor
        constraintEqualToConstant:MFLContentWidth].active = YES;
    [stack addArrangedSubview:self.behaviorPopup];

    self.maxDurationValueField =
        [self valueFieldWithAction:@selector(maxDurationFieldChanged:)];
    self.maxDurationButtons = [self
        adjustmentButtonsWithDeltas:@[@(-100), @(-10), @10, @100]
                            action:@selector(adjustMaxDuration:)];
    self.maxDurationGroup = [self
        adjustmentGroupWithTitle:@"最多持续"
                      valueField:self.maxDurationValueField
                         buttons:self.maxDurationButtons];
    [stack addArrangedSubview:self.maxDurationGroup];
    [stack setCustomSpacing:12 afterView:self.maxDurationGroup];

    self.longHoldCheckbox = [NSButton
        checkboxWithTitle:@"长按超过指定时长后保持启用"
                   target:self
                   action:@selector(toggleLongHold:)];
    self.longHoldCheckbox.controlSize = NSControlSizeSmall;
    [stack addArrangedSubview:self.longHoldCheckbox];

    self.longDurationValueField =
        [self valueFieldWithAction:@selector(longDurationFieldChanged:)];
    self.longDurationButtons = [self
        adjustmentButtonsWithDeltas:@[@(-100), @(-10), @10, @100]
                            action:@selector(adjustLongDuration:)];
    self.longDurationGroup = [self
        adjustmentGroupWithTitle:@"长按判定"
                      valueField:self.longDurationValueField
                         buttons:self.longDurationButtons];
    [stack addArrangedSubview:self.longDurationGroup];
    [stack addArrangedSubview:[self separator]];

    self.diagnosticsCheckbox = [NSButton
        checkboxWithTitle:@"记录诊断日志（仅排查用）"
                   target:self
                   action:@selector(toggleDiagnostics:)];
    self.diagnosticsCheckbox.controlSize = NSControlSizeSmall;
    self.diagnosticsOpenButton = [self button:@"查看诊断文件"
        action:@selector(openDiagnostics:)
           tag:0];
    self.diagnosticsOpenButton.controlSize = NSControlSizeSmall;
    [self.diagnosticsOpenButton.widthAnchor
        constraintEqualToConstant:110].active = YES;
    [stack addArrangedSubview:[self horizontalRow:@[
        self.diagnosticsCheckbox,
        self.diagnosticsOpenButton
    ]]];

    self.restoreButton =
        [self button:@"恢复默认设置"
               action:@selector(restoreDefaults:)
                  tag:0];
    self.quitButton =
        [self button:@"退出菜单栏工具"
               action:@selector(quitApplication:)
                  tag:0];
    [self.restoreButton.widthAnchor constraintEqualToConstant:197].active = YES;
    [self.quitButton.widthAnchor constraintEqualToConstant:197].active = YES;
    [stack addArrangedSubview:
        [self horizontalRow:@[self.restoreButton, self.quitButton]]];

    [contentView layoutSubtreeIfNeeded];
    CGFloat naturalHeight = ceil(stack.fittingSize.height);
    contentView.frame =
        NSMakeRect(0, 0, MFLPanelWidth, MAX(naturalHeight, 100.0));
    [NSLayoutConstraint activateConstraints:@[
        [stack.bottomAnchor
            constraintEqualToAnchor:contentView.bottomAnchor]
    ]];
    [contentView layoutSubtreeIfNeeded];

    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = contentView;
    self.popover = [[NSPopover alloc] init];
    self.popover.contentViewController = controller;
    self.popover.contentSize = contentView.frame.size;
    self.popover.behavior = NSPopoverBehaviorTransient;
    self.popover.animates = YES;
}

- (void)connectControlAtPath:(NSString *)path {
    self.controlClient = [[MFLControlClient alloc] initWithPath:path];
    __weak MFLMenuDelegate *weakSelf = self;
    self.controlClient.messageHandler = ^(NSDictionary *message) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf applyControlMessage:message];
        });
    };
    self.controlClient.connectionHandler = ^(BOOL connected) {
        dispatch_async(dispatch_get_main_queue(), ^{
            weakSelf.controlConnected = connected;
            if (connected) {
                if (weakSelf.activity == nil) {
                    weakSelf.activity = [[NSProcessInfo processInfo]
                        beginActivityWithOptions:
                            NSActivityUserInitiated
                                          reason:@"Metal Frame Limiter control UI"];
                }
                if (weakSelf.requestStateOnConnect) {
                    weakSelf.requestStateOnConnect = NO;
                    [weakSelf.controlClient send:@{
                        @"t": @"cmd",
                        @"cmd": @"request_state",
                    }];
                }
                if (weakSelf.pendingCommand != nil) {
                    NSDictionary *pending = weakSelf.pendingCommand;
                    weakSelf.pendingCommand = nil;
                    [weakSelf sendControlCommand:pending];
                }
            } else {
                weakSelf.statusLabel.stringValue = @"等待控制端连接...";
            }
            [weakSelf updateInterface];
        });
    };
    [self.controlClient start];
}

- (void)startControlClient {
    char directory[MFL_CONTROL_PATH_LENGTH];
    if (!MFLGetControlDirectory(directory, sizeof(directory))) {
        return;
    }
    NSString *gamePath = [NSString stringWithFormat:@"%s/game.sock", directory];
    [self connectControlAtPath:gamePath];
}

- (BOOL)control:(NSControl *)control
        textShouldEndEditing:(NSText *)fieldEditor {
    NSString *text = fieldEditor.string ?: @"";
    double value = text.doubleValue;
    if (control == self.targetValueField) {
        if (!isfinite(value) || value < 1.0 || value > 1000.0) {
            NSBeep();
            return NO;
        }
    } else if (control == self.maxDurationValueField) {
        if (!isfinite(value) || value < 20.0 || value > 60000.0) {
            NSBeep();
            return NO;
        }
    } else if (control == self.longDurationValueField) {
        if (!isfinite(value) || value < 20.0 || value > 60000.0) {
            NSBeep();
            return NO;
        }
    }
    return YES;
}

- (void)applyControlMessage:(NSDictionary *)message {
    NSString *type = message[@"t"];
    if ([type isEqualToString:@"state"]) {
        uint64_t appliedSeq = [message[@"applied_seq"] unsignedLongLongValue];
        self.lastAppliedSeq = appliedSeq;
        if (appliedSeq != 0 && self.pendingCommandSeq != 0 &&
            appliedSeq >= self.pendingCommandSeq) {
            self.pendingCommandSeq = 0;
            self.targetConfigPending = NO;
            self.behaviorConfigPending = NO;
            self.captureConfigPending = NO;
            self.shortcutConfigPending = NO;
            self.shortcutListenerConfigPending = NO;
            self.diagnosticsConfigPending = NO;
        }
        NSMutableString *status = [NSMutableString string];
        [status appendFormat:@"pid=%d\n", [message[@"pid"] intValue]];
        [status appendFormat:@"target_fps=%.3f\n", [message[@"target"] doubleValue]];
        [status appendFormat:@"selected_fps=%.3f\n", [message[@"selected"] doubleValue]];
        [status appendFormat:@"source=%@\n", message[@"source"] ?: @""];
        [status appendFormat:@"press_behavior_mode=%d\n", [message[@"mode"] intValue]];
        [status appendFormat:@"max_press_duration_ms=%.3f\n", [message[@"max_ms"] doubleValue]];
        [status appendFormat:@"long_hold_enabled=%d\n", [message[@"long"] boolValue] ? 1 : 0];
        [status appendFormat:@"long_hold_duration_ms=%.3f\n", [message[@"long_ms"] doubleValue]];
        [status appendFormat:@"gamepad_connected=%d\n", [message[@"gamepad_connected"] boolValue] ? 1 : 0];
        [status appendFormat:@"gamepad_bound_button_available=%d\n", [message[@"gamepad_available"] boolValue] ? 1 : 0];
        [status appendFormat:@"gamepad_bound_button=%@\n", message[@"gamepad_bound"] ?: @""];
        [status appendFormat:@"gamepad_shortcut_enabled=%d\n", [message[@"gamepad_shortcut_enabled"] boolValue] ? 1 : 0];
        [status appendFormat:@"gamepad_capture_mode=%d\n", [message[@"gamepad_capture"] boolValue] ? 1 : 0];
        [status appendFormat:@"keyboard_capture_mode=%d\n", [message[@"keyboard_capture"] boolValue] ? 1 : 0];
        [status appendFormat:@"keyboard_shortcut=%@\n", message[@"keyboard"] ?: @""];
        [status appendFormat:@"keyboard_shortcut_enabled=%d\n",
            [message[@"keyboard_shortcut_enabled"] boolValue] ? 1 : 0];
        [status appendFormat:@"keyboard_event_status=%@\n",
            message[@"keyboard_event_status"] ?: @""];
        if (message[@"diagnostics"] != nil) {
            BOOL diagnostics = [message[@"diagnostics"] boolValue];
            if (!self.diagnosticsConfigPending ||
                diagnostics == self.pendingDiagnostics ||
                (appliedSeq != 0 &&
                 appliedSeq >= self.pendingCommandSeq)) {
                self.diagnosticsConfigPending = NO;
                self.diagnosticsEnabled = diagnostics;
            }
        }
        [self applyStatusText:status];
    }
}

- (void)sendControlCommand:(NSDictionary *)command {
    if (!self.controlConnected || self.controlClient == nil) {
        self.pendingCommand = [command copy];
        return;
    }
    NSMutableDictionary *message = [command mutableCopy];
    message[@"t"] = @"cmd";
    message[@"seq"] = @(++self.controlSeq);
    self.pendingCommandSeq = self.controlSeq;
    [self.controlClient send:message];
}

- (void)sendCommandForControlPath:(NSString *)path value:(NSString *)value {
    NSString *leaf = path.lastPathComponent;
    NSString *trimmed = [value stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([leaf isEqualToString:@"target_fps"]) {
        [self sendControlCommand:@{@"cmd": @"set_target",
                                   @"fps": @(trimmed.doubleValue)}];
    } else if ([leaf isEqualToString:@"selected_fps.txt"]) {
        [self sendControlCommand:@{@"cmd": @"set_selected",
                                   @"fps": @(trimmed.doubleValue)}];
    } else if ([leaf isEqualToString:@"press_behavior_mode.txt"] ||
               [leaf isEqualToString:@"max_press_duration_ms.txt"] ||
               [leaf isEqualToString:@"long_hold_enabled.txt"] ||
               [leaf isEqualToString:@"long_hold_duration_ms.txt"]) {
        [self sendControlCommand:@{
            @"cmd": @"set_behavior",
            @"mode": @(self.behaviorMode),
            @"max_ms": @(self.maxDurationMS),
            @"long": @(self.longHoldEnabled),
            @"long_ms": @(self.longDurationMS),
        }];
    } else if ([leaf isEqualToString:@"gamepad_binding.txt"]) {
        [self sendControlCommand:@{@"cmd": @"set_binding",
                                   @"gamepad": trimmed}];
    } else if ([leaf isEqualToString:@"keyboard_shortcut.txt"]) {
        NSArray<NSString *> *parts = [trimmed componentsSeparatedByString:@"|"];
        if ([trimmed.lowercaseString isEqualToString:@"none"] ||
            trimmed.length == 0) {
            [self sendControlCommand:@{
                @"cmd": @"set_binding",
                @"keyboard": @"(none)",
                @"keyboard_code": @0,
                @"keyboard_mods": @0,
            }];
        } else if (parts.count >= 2) {
            [self sendControlCommand:@{
                @"cmd": @"set_binding",
                @"keyboard": parts.count >= 3 ? parts[2] : trimmed,
                @"keyboard_code": @(parts[0].intValue),
                @"keyboard_mods": @(parts[1].intValue),
            }];
        }
    } else if ([leaf isEqualToString:@"gamepad_shortcut_enabled.txt"]) {
        [self sendControlCommand:@{@"cmd": @"set_gamepad_enabled",
                                   @"enabled": @(trimmed.intValue != 0)}];
    } else if ([leaf isEqualToString:@"gamepad_capture_request.txt"]) {
        [self sendControlCommand:@{@"cmd": @"capture",
                                   @"start": @(trimmed.length > 0)}];
    } else if ([leaf isEqualToString:@"gamepad_captured_button.txt"]) {
        if (trimmed.length > 0) {
            [self sendControlCommand:@{@"cmd": @"set_binding",
                                       @"gamepad": trimmed}];
        }
    }
}


- (void)commitActiveFieldEditing {
    NSTextField *field = [self activeConfigField];
    if (field == nil) {
        return;
    }

    NSText *editor = field.currentEditor;
    NSString *enteredText =
        editor.string.length > 0 ? editor.string : field.stringValue;
    double value = enteredText.doubleValue;
    self.committingConfigField = YES;
    self.editingConfigField = nil;
    [field.window makeFirstResponder:
        field.window.contentView];
    if (field == self.targetValueField) {
        [self setSelectedFPS:value];
        [self setEditor:editor
                 orField:field
                    text:[NSString stringWithFormat:
                        @"%.0f", self.selectedFPS]];
    } else if (field == self.maxDurationValueField) {
        [self setMaxDurationMS:value];
        [self setEditor:editor
                 orField:field
                    text:[NSString stringWithFormat:
                        @"%.0f", self.maxDurationMS]];
    } else if (field == self.longDurationValueField) {
        [self setLongDurationMS:value];
        [self setEditor:editor
                 orField:field
                    text:[NSString stringWithFormat:
                        @"%.0f", self.longDurationMS]];
    }
    self.committingConfigField = NO;
}

- (NSTextField *)activeConfigField {
    if (self.editingConfigField != nil &&
        self.editingConfigField.currentEditor != nil) {
        return self.editingConfigField;
    }
    for (NSTextField *field in @[
        self.targetValueField ?: (id)[NSNull null],
        self.maxDurationValueField ?: (id)[NSNull null],
        self.longDurationValueField ?: (id)[NSNull null]
    ]) {
        if (![field isKindOfClass:[NSTextField class]]) {
            continue;
        }
        if (field.currentEditor != nil) {
            return field;
        }
    }
    return nil;
}

- (void)setEditor:(NSText *)editor
          orField:(NSTextField *)field
             text:(NSString *)text {
    if (editor != nil) {
        editor.string = text;
    }
    field.stringValue = text;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self stopKeyboardCaptureMonitor];
    [self stopControlClient];
    if (self.activity != nil) {
        [[NSProcessInfo processInfo] endActivity:self.activity];
        self.activity = nil;
    }
    if (self.fieldClickMonitor != nil) {
        [NSEvent removeMonitor:self.fieldClickMonitor];
        self.fieldClickMonitor = nil;
    }
    if (self.gameExitSource != nil) {
        dispatch_source_cancel(self.gameExitSource);
        self.gameExitSource = nil;
    }
    if (self.exitFallbackTimer != nil) {
        dispatch_source_cancel(self.exitFallbackTimer);
        self.exitFallbackTimer = nil;
    }
}

- (void)stopControlClient {
    [self.controlClient stop];
    self.controlClient = nil;
    self.controlConnected = NO;
    self.requestStateOnConnect = NO;
    self.pendingCommand = nil;
    if (self.activity != nil) {
        [[NSProcessInfo processInfo] endActivity:self.activity];
        self.activity = nil;
    }
}

- (void)focusPopover {
    NSWindow *window = self.popover.contentViewController.view.window;
    if (window == nil) return;
    [NSApp activateIgnoringOtherApps:YES];
    [window makeKeyWindow];
    [window makeFirstResponder:window.contentView];
}

- (void)popoverDidShow:(NSNotification *)notification {
    (void)notification;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self focusPopover];
    });
}

- (void)popoverDidClose:(NSNotification *)notification {
    (void)notification;
    if (self.keyboardCapturing) {
        self.keyboardCapturing = NO;
        [self stopKeyboardCaptureMonitor];
    }
    if (self.gamepadCapturing) {
        self.gamepadCapturing = NO;
        [self sendControlCommand:@{@"cmd": @"capture", @"start": @NO}];
    }
    [self stopControlClient];
    [self updateInterface];
}

- (void)togglePopover:(id)sender {
    (void)sender;
    if (self.popover.shown) {
        [self commitActiveFieldEditing];
        [self.popover performClose:nil];
    } else {
        [self updateInterface];
        if (self.controlClient == nil) {
            self.requestStateOnConnect = YES;
            [self startControlClient];
        }
        [NSApp activateIgnoringOtherApps:YES];
        [self.popover showRelativeToRect:self.statusItem.button.bounds
                                  ofView:self.statusItem.button
                           preferredEdge:NSRectEdgeMinY];
        [self focusPopover];
    }
}

- (void)watchGameProcess:(pid_t)pid {
    if (pid <= 0 || pid == self.watchedPID) {
        return;
    }
    self.watchedPID = pid;
    self.gamePID = pid;
    if (self.gameExitSource != nil) {
        dispatch_source_cancel(self.gameExitSource);
        self.gameExitSource = nil;
    }
    if (self.exitFallbackTimer != nil) {
        dispatch_source_cancel(self.exitFallbackTimer);
        self.exitFallbackTimer = nil;
    }

    self.gameExitSource = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_PROC,
        (uintptr_t)pid,
        DISPATCH_PROC_EXIT,
        dispatch_get_main_queue()
    );
    if (self.gameExitSource != nil) {
        __weak MFLMenuDelegate *weakSelf = self;
        dispatch_source_set_event_handler(self.gameExitSource, ^{
            [weakSelf gameDidExit:pid];
        });
        dispatch_resume(self.gameExitSource);
    } else {
        self.exitFallbackTimer = dispatch_source_create(
            DISPATCH_SOURCE_TYPE_TIMER,
            0,
            0,
            dispatch_get_main_queue()
        );
        dispatch_source_set_timer(
            self.exitFallbackTimer,
            DISPATCH_TIME_NOW,
            100ULL * NSEC_PER_MSEC,
            20ULL * NSEC_PER_MSEC
        );
        __weak MFLMenuDelegate *weakSelf = self;
        dispatch_source_set_event_handler(self.exitFallbackTimer, ^{
            if (!MFLProcessAlive(pid)) {
                [weakSelf gameDidExit:pid];
            }
        });
        dispatch_resume(self.exitFallbackTimer);
    }
}

- (void)gameDidExit:(pid_t)pid {
    if (pid != self.watchedPID && pid != self.gamePID) {
        return;
    }
    self.gameLoaded = NO;
    self.statusItem.button.title = @"MFL";
    [NSApp terminate:nil];
}

- (void)applyStatusText:(NSString *)status {
    pid_t statusPID = -1;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];

    if (self.targetConfigPending &&
        now > self.targetPendingDeadline) {
        self.targetConfigPending = NO;
    }
    if (self.behaviorConfigPending &&
        now > self.behaviorPendingDeadline) {
        self.behaviorConfigPending = NO;
    }
    if (self.captureConfigPending &&
        now > self.capturePendingDeadline) {
        self.captureConfigPending = NO;
    }
    if (self.shortcutConfigPending &&
        now > self.shortcutPendingDeadline) {
        self.shortcutConfigPending = NO;
    }
    if (self.shortcutListenerConfigPending &&
        now > self.shortcutListenerPendingDeadline) {
        self.shortcutListenerConfigPending = NO;
    }
    if (self.diagnosticsConfigPending &&
        now > self.diagnosticsPendingDeadline) {
        self.diagnosticsConfigPending = NO;
    }

    if (status.length > 0) {
        statusPID = (pid_t)MFLParseValueFor(status, @"pid=");
        double target =
            MAX(0.0, MFLParseValueFor(status, @"target_fps="));
        double selected =
            MAX(1.0, MFLParseValueFor(status, @"selected_fps="));
        NSInteger mode = MIN(2, (NSInteger)MAX(0.0,
            MFLParseValueFor(status, @"press_behavior_mode=")));
        double maxDuration = MAX(20.0,
            MFLParseValueFor(status, @"max_press_duration_ms="));
        double longDuration = MAX(20.0,
            MFLParseValueFor(status, @"long_hold_duration_ms="));
        BOOL longHold =
            MFLParseValueFor(status, @"long_hold_enabled=") != 0.0;
        BOOL gamepadCapture =
            MFLParseValueFor(status, @"gamepad_capture_mode=") != 0.0;
        BOOL keyboardCapture =
            MFLParseValueFor(status, @"keyboard_capture_mode=") != 0.0;
        BOOL gamepadShortcutEnabled =
            MFLParseValueFor(
                status,
                @"gamepad_shortcut_enabled="
            ) != 0.0;
        BOOL keyboardShortcutEnabled =
            MFLParseValueFor(
                status,
                @"keyboard_shortcut_enabled="
            ) != 0.0;
        NSString *keyboardEventStatus = @"";
        NSString *keyboardShortcut = self.keyboardLabel.stringValue;
        NSString *gamepadShortcut = self.gamepadLabel.stringValue;
        NSString *source = @"";

        for (NSString *line in
             [status componentsSeparatedByString:@"\n"]) {
            if ([line hasPrefix:@"source="]) {
                source =
                    [line substringFromIndex:@"source=".length];
            } else if ([line hasPrefix:@"keyboard_shortcut="]) {
                keyboardShortcut =
                    [NSString stringWithFormat:@"键盘：%@",
                        [line substringFromIndex:
                            @"keyboard_shortcut=".length]];
            } else if ([line hasPrefix:@"gamepad_bound_button="]) {
                gamepadShortcut =
                    [NSString stringWithFormat:@"手柄：%@",
                        [line substringFromIndex:
                            @"gamepad_bound_button=".length]];
            } else if ([line hasPrefix:@"keyboard_event_status="]) {
                keyboardEventStatus =
                    [line substringFromIndex:
                        @"keyboard_event_status=".length];
            }
        }

        BOOL targetMatches =
            MFLValuesMatch(target, self.pendingTargetFPS) &&
            MFLValuesMatch(selected, self.pendingSelectedFPS);
        BOOL externalTargetChange =
            [source hasPrefix:@"keyboard"] ||
            [source hasPrefix:@"gamepad"];
        if (!self.targetConfigPending ||
            targetMatches ||
            externalTargetChange) {
            self.targetConfigPending = NO;
            self.targetFPS = target;
            _selectedFPS = selected;
        }

        BOOL behaviorMatches =
            mode == self.pendingBehaviorMode &&
            MFLValuesMatch(maxDuration, self.pendingMaxDurationMS) &&
            MFLValuesMatch(longDuration, self.pendingLongDurationMS) &&
            longHold == self.pendingLongHoldEnabled;
        if (!self.behaviorConfigPending || behaviorMatches) {
            self.behaviorConfigPending = NO;
            self.behaviorMode = mode;
            _maxDurationMS = maxDuration;
            _longDurationMS = longDuration;
            self.longHoldEnabled = longHold;
        }

        /* Keyboard recording is local to this menu process; plugin state
           must not cancel it. Gamepad capture is plugin-owned. */
        self.gamepadCapturing = gamepadCapture;
        if (!self.keyboardCapturing) {
            self.keyboardCapturing = keyboardCapture;
        }
        self.captureConfigPending = NO;

        BOOL shortcutMatches =
            [keyboardShortcut isEqualToString:self.pendingKeyboardShortcut] &&
            [gamepadShortcut isEqualToString:self.pendingGamepadShortcut];
        BOOL externalShortcutChange =
            [source containsString:@"shortcut"] ||
            [source containsString:@"capture_complete"];
        if (!self.shortcutConfigPending ||
            shortcutMatches ||
            externalShortcutChange) {
            self.shortcutConfigPending = NO;
            self.keyboardLabel.stringValue = keyboardShortcut;
            self.gamepadLabel.stringValue = gamepadShortcut;
        }

        if (!self.shortcutListenerConfigPending ||
            gamepadShortcutEnabled ==
                self.pendingGamepadShortcutEnabled) {
            self.shortcutListenerConfigPending = NO;
            self.gamepadShortcutEnabled = gamepadShortcutEnabled;
        }
        if ([keyboardEventStatus isEqualToString:@"permission_pending"] ||
            [keyboardEventStatus isEqualToString:@"create_failed"] ||
            [keyboardEventStatus isEqualToString:@"thread_failed"]) {
            self.keyboardShortcutEnabled = NO;
            self.keyboardPermissionWarning = YES;
        } else if (keyboardShortcutEnabled) {
            self.keyboardShortcutEnabled = YES;
            self.keyboardPermissionWarning = NO;
        } else if (![keyboardEventStatus isEqualToString:@"permission_pending"]) {
            self.keyboardShortcutEnabled = NO;
        }
    }

    if (statusPID > 0) {
        self.gamePID = statusPID;
    }
    BOOL alive = MFLProcessAlive(self.gamePID);
    self.gameLoaded = alive;
    if (alive) {
        self.hasSeenGame = YES;
        [self watchGameProcess:self.gamePID];
    } else if (self.hasSeenGame || self.autoExitPID > 0) {
        [self gameDidExit:self.gamePID];
        return;
    }

    [self updateInterface];
}

- (void)updateInterface {
    self.statusItem.button.title = @"MFL";
    BOOL connected = self.controlConnected;
    BOOL interactive = connected && self.gameLoaded;
    self.connectionLabel.stringValue = connected
        ? @"游戏插件已连接"
        : @"游戏插件未连接";
    self.connectionLabel.textColor = connected
        ? NSColor.systemGreenColor
        : NSColor.systemRedColor;

    if (!connected) {
        self.statusLabel.stringValue = @"当前未连接，目标 --";
        self.toggleButton.title = @"启用限帧";
    } else if (!self.gameLoaded) {
        self.statusLabel.stringValue = @"等待插件状态...";
        self.toggleButton.title = @"启用限帧";
    } else if (self.targetFPS > 0.0) {
        self.statusLabel.stringValue =
            [NSString stringWithFormat:@"当前已启用限帧，目标 %.0f FPS",
                self.selectedFPS];
        self.toggleButton.title =
            [NSString stringWithFormat:@"关闭限帧（%.0f FPS）",
                self.selectedFPS];
    } else {
        self.statusLabel.stringValue =
            [NSString stringWithFormat:@"当前未启用限帧，目标 %.0f FPS",
                self.selectedFPS];
        self.toggleButton.title =
            [NSString stringWithFormat:@"启用限帧（%.0f FPS）",
                self.selectedFPS];
    }
    self.toggleButton.enabled = interactive;

    if (self.targetValueField.currentEditor == nil) {
        self.targetValueField.stringValue =
            [NSString stringWithFormat:@"%.0f", self.selectedFPS];
    }
    self.targetValueField.enabled = interactive;
    for (NSButton *button in self.targetAdjustmentButtons) {
        button.enabled = interactive;
    }
    for (NSButton *button in self.presetButtons) {
        button.enabled = interactive;
        button.state = button.tag == (NSInteger)self.selectedFPS
            ? NSControlStateValueOn
            : NSControlStateValueOff;
    }

    if (self.targetValueField.currentEditor == nil) {
        self.targetValueField.stringValue =
            [NSString stringWithFormat:@"%.0f", self.selectedFPS];
    }
    self.targetValueField.enabled = self.gameLoaded;
    for (NSButton *button in self.targetAdjustmentButtons) {
        button.enabled = self.gameLoaded;
    }
    for (NSButton *button in self.presetButtons) {
        button.enabled = self.gameLoaded;
        button.state = button.tag == (NSInteger)self.selectedFPS
            ? NSControlStateValueOn
            : NSControlStateValueOff;
    }

    NSString *keyboardName = self.keyboardLabel.stringValue;
    keyboardName = [keyboardName stringByReplacingOccurrencesOfString:@"键盘："
                                                           withString:@""];
    if (keyboardName.length == 0 || [keyboardName isEqualToString:@"(none)"]) {
        keyboardName = @"未录入";
    }
    NSString *gamepadName = self.gamepadLabel.stringValue;
    gamepadName = [gamepadName stringByReplacingOccurrencesOfString:@"手柄："
                                                         withString:@""];
    if (gamepadName.length == 0 || [gamepadName isEqualToString:@"(none)"]) {
        gamepadName = @"未录入";
    }
    NSString *keyboardTitle = [NSString stringWithFormat:
        @"启用键盘快捷键：%@", keyboardName];
    if (self.keyboardPermissionWarning) {
        keyboardTitle = [keyboardTitle stringByAppendingString:
            @"（需开启游戏输入监控权限）"];
    }
    self.keyboardShortcutEnabledCheckbox.title = keyboardTitle;
    self.keyboardShortcutEnabledCheckbox.state =
        self.keyboardShortcutEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    self.keyboardShortcutEnabledCheckbox.enabled = interactive;
    self.keyboardPermissionButton.hidden = !self.keyboardPermissionWarning;
    self.keyboardPermissionButton.enabled = interactive;

    self.keyboardRecordButton.title =
        self.keyboardCapturing ? @"取消录制" : @"录入";
    self.keyboardRecordButton.enabled =
        self.keyboardCapturing ||
        (interactive && self.keyboardShortcutEnabled);
    self.keyboardClearButton.enabled =
        interactive && self.keyboardShortcutEnabled &&
        ![keyboardName isEqualToString:@"未录入"];

    self.gamepadShortcutEnabledCheckbox.title =
        [NSString stringWithFormat:@"启用手柄快捷键：%@", gamepadName];
    self.gamepadShortcutEnabledCheckbox.state =
        self.gamepadShortcutEnabled
            ? NSControlStateValueOn
            : NSControlStateValueOff;
    self.gamepadShortcutEnabledCheckbox.enabled = interactive;
    self.gamepadRecordButton.title =
        self.gamepadCapturing ? @"取消录制" : @"录入";
    self.gamepadRecordButton.enabled =
        self.gamepadCapturing ||
        (interactive && self.gamepadShortcutEnabled);
    self.gamepadClearButton.enabled =
        interactive && self.gamepadShortcutEnabled &&
        ![gamepadName isEqualToString:@"未录入"];
    self.diagnosticsCheckbox.state =
        self.diagnosticsEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    self.quitButton.enabled = YES;
    self.restoreButton.enabled = interactive;
    self.diagnosticsCheckbox.enabled = interactive;
    self.diagnosticsOpenButton.enabled = YES;

    for (NSMenuItem *item in self.behaviorPopup.itemArray) {
        if (item.tag == self.behaviorMode) {
            [self.behaviorPopup selectItem:item];
            break;
        }
    }
    self.behaviorPopup.enabled = interactive;

    if (self.maxDurationValueField.currentEditor == nil) {
        self.maxDurationValueField.stringValue =
            [NSString stringWithFormat:@"%.0f", self.maxDurationMS];
    }
    BOOL maxActive = interactive && self.behaviorMode == 2;
    [self setGroup:self.maxDurationGroup active:maxActive];

    self.longHoldCheckbox.state = self.longHoldEnabled
        ? NSControlStateValueOn
        : NSControlStateValueOff;
    self.longHoldCheckbox.enabled =
        interactive &&
        (self.behaviorMode == 1 || self.behaviorMode == 2);

    if (self.longDurationValueField.currentEditor == nil) {
        self.longDurationValueField.stringValue =
            [NSString stringWithFormat:@"%.0f", self.longDurationMS];
    }
    BOOL longActive =
        interactive &&
        self.longHoldEnabled &&
        (self.behaviorMode == 1 || self.behaviorMode == 2);
    [self setGroup:self.longDurationGroup active:longActive];
}

- (void)setGroup:(NSStackView *)group active:(BOOL)active {
    group.alphaValue = active ? 1.0 : 0.38;
    for (NSView *view in group.arrangedSubviews) {
        [self setView:view enabled:active];
    }
}

- (void)setView:(NSView *)view enabled:(BOOL)enabled {
    if ([view isKindOfClass:[NSControl class]]) {
        ((NSControl *)view).enabled = enabled;
    }
    if ([view isKindOfClass:[NSStackView class]]) {
        for (NSView *child in ((NSStackView *)view).arrangedSubviews) {
            [self setView:child enabled:enabled];
        }
    }
}

- (void)markTargetConfigurationChanged {
    self.targetConfigPending = YES;
    self.pendingTargetFPS = self.targetFPS;
    self.pendingSelectedFPS = self.selectedFPS;
    self.targetPendingDeadline =
        [NSDate timeIntervalSinceReferenceDate] + 3.0;
}

- (void)markBehaviorConfigurationChanged {
    self.behaviorConfigPending = YES;
    self.pendingBehaviorMode = self.behaviorMode;
    self.pendingMaxDurationMS = self.maxDurationMS;
    self.pendingLongDurationMS = self.longDurationMS;
    self.pendingLongHoldEnabled = self.longHoldEnabled;
    self.behaviorPendingDeadline =
        [NSDate timeIntervalSinceReferenceDate] + 3.0;
}

- (void)markCaptureConfigurationChanged {
    self.captureConfigPending = YES;
    self.pendingGamepadCapturing = self.gamepadCapturing;
    self.pendingKeyboardCapturing = self.keyboardCapturing;
    self.capturePendingDeadline =
        [NSDate timeIntervalSinceReferenceDate] + 3.0;
}

- (void)markShortcutConfigurationChanged {
    self.shortcutConfigPending = YES;
    self.pendingKeyboardShortcut = self.keyboardLabel.stringValue;
    self.pendingGamepadShortcut = self.gamepadLabel.stringValue;
    self.shortcutPendingDeadline =
        [NSDate timeIntervalSinceReferenceDate] + 3.0;
}

- (void)markShortcutListenerConfigurationChanged {
    self.shortcutListenerConfigPending = YES;
    self.pendingGamepadShortcutEnabled =
        self.gamepadShortcutEnabled;
    self.shortcutListenerPendingDeadline =
        [NSDate timeIntervalSinceReferenceDate] + 3.0;
}

- (void)queueControlValue:(NSString *)value path:(const char *)path {
    if (path == NULL || value == nil || !self.controlConnected) {
        return;
    }
    NSString *key = [NSString stringWithUTF8String:path];
    if (key.length == 0) return;
    [self sendCommandForControlPath:key value:value];
}

- (void)queueTargetFPS:(double)target {
    char path[MFL_CONTROL_PATH_LENGTH];
    char text[64];
    if (MFLTargetPath(path, sizeof(path))) {
        snprintf(text, sizeof(text), "%.3f\n", target);
        [self queueControlValue:
            [NSString stringWithUTF8String:text] path:path];
    }
}

- (void)queueSelectedFPS:(double)selected {
    char path[MFL_CONTROL_PATH_LENGTH];
    char text[64];
    if (MFLSelectedFPSPath(path, sizeof(path))) {
        snprintf(text, sizeof(text), "%.3f\n", selected);
        [self queueControlValue:
            [NSString stringWithUTF8String:text] path:path];
    }
}

- (void)setSelectedFPS:(double)selected {
    double clamped = MIN(1000.0, MAX(1.0, round(selected)));
    _selectedFPS = clamped;
    [self queueSelectedFPS:clamped];
    if (self.targetFPS > 0.0) {
        self.targetFPS = clamped;
        [self queueTargetFPS:clamped];
    }
    [self markTargetConfigurationChanged];
    [self updateInterface];
}

- (void)toggleLimit:(id)sender {
    (void)sender;
    [self commitActiveFieldEditing];
    self.targetFPS = self.targetFPS > 0.0 ? 0.0 : self.selectedFPS;
    [self markTargetConfigurationChanged];
    [self queueTargetFPS:self.targetFPS];
    [self updateInterface];
}

- (void)selectPresetTarget:(NSButton *)sender {
    [self commitActiveFieldEditing];
    [self setSelectedFPS:(double)sender.tag];
}

- (void)adjustTarget:(NSButton *)sender {
    [self commitActiveFieldEditing];
    [self setSelectedFPS:self.selectedFPS + (double)sender.tag];
}

- (void)targetFieldChanged:(NSTextField *)sender {
    [self setSelectedFPS:sender.doubleValue];
}

- (void)controlTextDidBeginEditing:(NSNotification *)notification {
    NSTextField *field = notification.object;
    self.editingConfigField = field;
}

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    if (self.committingConfigField) {
        return;
    }
    NSTextField *field = notification.object;
    self.editingConfigField = nil;
    if (field == self.targetValueField) {
        [self targetFieldChanged:field];
    } else if (field == self.maxDurationValueField) {
        [self maxDurationFieldChanged:field];
    } else if (field == self.longDurationValueField) {
        [self longDurationFieldChanged:field];
    }
}

- (void)selectBehaviorMode:(NSPopUpButton *)sender {
    [self commitActiveFieldEditing];
    self.behaviorMode = sender.selectedItem.tag;
    [self markBehaviorConfigurationChanged];
    char path[MFL_CONTROL_PATH_LENGTH];
    char text[32];
    if (MFLPressBehaviorModePath(path, sizeof(path))) {
        snprintf(text, sizeof(text), "%ld\n", (long)self.behaviorMode);
        [self queueControlValue:
            [NSString stringWithUTF8String:text] path:path];
    }
    [self updateInterface];
}

- (void)toggleLongHold:(id)sender {
    (void)sender;
    [self commitActiveFieldEditing];
    self.longHoldEnabled = !self.longHoldEnabled;
    [self markBehaviorConfigurationChanged];
    char path[MFL_CONTROL_PATH_LENGTH];
    if (MFLongHoldEnabledPath(path, sizeof(path))) {
        [self queueControlValue:
            self.longHoldEnabled ? @"1\n" : @"0\n"
                              path:path];
    }
    [self updateInterface];
}

- (void)setMaxDurationMS:(double)value {
    double clamped = round(MIN(60000.0, MAX(20.0, value)));
    _maxDurationMS = clamped;
    [self markBehaviorConfigurationChanged];
    char path[MFL_CONTROL_PATH_LENGTH];
    char text[64];
    if (MFLMaxPressDurationPath(path, sizeof(path))) {
        snprintf(text, sizeof(text), "%.0f\n", clamped);
        [self queueControlValue:
            [NSString stringWithUTF8String:text] path:path];
    }
    [self updateInterface];
}

- (void)adjustMaxDuration:(NSButton *)sender {
    [self commitActiveFieldEditing];
    [self setMaxDurationMS:self.maxDurationMS + (double)sender.tag];
}

- (void)maxDurationFieldChanged:(NSTextField *)sender {
    [self setMaxDurationMS:sender.doubleValue];
}

- (void)setLongDurationMS:(double)value {
    double clamped = round(MIN(60000.0, MAX(20.0, value)));
    _longDurationMS = clamped;
    [self markBehaviorConfigurationChanged];
    char path[MFL_CONTROL_PATH_LENGTH];
    char text[64];
    if (MFLongHoldDurationPath(path, sizeof(path))) {
        snprintf(text, sizeof(text), "%.0f\n", clamped);
        [self queueControlValue:
            [NSString stringWithUTF8String:text] path:path];
    }
    [self updateInterface];
}

- (void)adjustLongDuration:(NSButton *)sender {
    [self commitActiveFieldEditing];
    [self setLongDurationMS:self.longDurationMS + (double)sender.tag];
}

- (void)longDurationFieldChanged:(NSTextField *)sender {
    [self setLongDurationMS:sender.doubleValue];
}

- (void)toggleGamepadShortcutEnabled:(id)sender {
    (void)sender;
    [self commitActiveFieldEditing];
    self.gamepadShortcutEnabled =
        self.gamepadShortcutEnabledCheckbox.state == NSControlStateValueOn;
    if (!self.gamepadShortcutEnabled && self.gamepadCapturing) {
        self.gamepadCapturing = NO;
        [self sendControlCommand:@{@"cmd": @"capture", @"start": @NO}];
    }
    [self markShortcutListenerConfigurationChanged];
    [self sendControlCommand:@{
        @"cmd": @"set_gamepad_enabled",
        @"enabled": @(self.gamepadShortcutEnabled),
    }];
    [self updateInterface];
}

- (void)toggleKeyboardShortcutEnabled:(id)sender {
    (void)sender;
    [self commitActiveFieldEditing];
    self.keyboardShortcutEnabled =
        self.keyboardShortcutEnabledCheckbox.state == NSControlStateValueOn;
    self.keyboardPermissionWarning = NO;
    if (!self.keyboardShortcutEnabled && self.keyboardCapturing) {
        [self stopKeyboardCaptureMonitor];
        self.keyboardCapturing = NO;
    }
    [self sendControlCommand:@{
        @"cmd": @"set_keyboard_enabled",
        @"enabled": @(self.keyboardShortcutEnabled),
    }];
    [self updateInterface];
}

- (void)openInputMonitoringSettings:(id)sender {
    (void)sender;
    NSURL *url = [NSURL URLWithString:
        @"x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"];
    [[NSWorkspace sharedWorkspace] openURL:url];
}

static UInt32 MFLMenuCarbonModifiers(NSEvent *event) {
    NSEventModifierFlags flags =
        event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    UInt32 modifiers = 0;
    if (flags & NSEventModifierFlagControl) modifiers |= 4096;  /* controlKey */
    if (flags & NSEventModifierFlagOption) modifiers |= 2048;  /* optionKey */
    if (flags & NSEventModifierFlagShift) modifiers |= 512;    /* shiftKey */
    if (flags & NSEventModifierFlagCommand) modifiers |= 256;  /* cmdKey */
    return modifiers;
}

static NSString *MFLMenuKeyName(NSEvent *event) {
    switch (event.keyCode) {
        case 36: case 76: return @"Enter";
        case 48: return @"Tab";
        case 49: return @"Space";
        case 51: return @"Backspace";
        case 53: return @"Escape";
        case 71: return @"Clear";
        case 115: return @"Home";
        case 116: return @"PageUp";
        case 117: return @"Delete";
        case 119: return @"End";
        case 121: return @"PageDown";
        case 123: return @"Left";
        case 124: return @"Right";
        case 125: return @"Down";
        case 126: return @"Up";
        case 122: return @"F1";
        case 120: return @"F2";
        case 99:  return @"F3";
        case 118: return @"F4";
        case 96:  return @"F5";
        case 97:  return @"F6";
        case 98:  return @"F7";
        case 100: return @"F8";
        case 101: return @"F9";
        case 109: return @"F10";
        case 103: return @"F11";
        case 111: return @"F12";
        case 105: return @"F13";
        case 107: return @"F14";
        case 113: return @"F15";
        case 106: return @"F16";
        case 64:  return @"F17";
        case 79:  return @"F18";
        case 80:  return @"F19";
        case 90:  return @"F20";
        default: break;
    }
    NSString *key = event.charactersIgnoringModifiers.uppercaseString;
    if (key.length == 0) return nil;
    return key;
}

static NSString *MFLMenuKeyboardDisplay(NSEvent *event, UInt32 modifiers) {
    NSString *key = MFLMenuKeyName(event);
    if (key.length == 0) return nil;
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (modifiers & 4096) [parts addObject:@"Control"];
    if (modifiers & 2048) [parts addObject:@"Option"];
    if (modifiers & 512) [parts addObject:@"Shift"];
    if (modifiers & 256) [parts addObject:@"Command"];
    [parts addObject:key];
    return [parts componentsJoinedByString:@"+"];
}

- (void)stopKeyboardCaptureMonitor {
    self.keyboardCaptureGeneration++;
    if (self.keyboardCaptureMonitor != nil) {
        [NSEvent removeMonitor:self.keyboardCaptureMonitor];
        self.keyboardCaptureMonitor = nil;
    }
}

- (void)startKeyboardCaptureMonitor {
    [self stopKeyboardCaptureMonitor];
    self.keyboardCaptureGeneration++;
    __weak MFLMenuDelegate *weakSelf = self;
    self.keyboardCaptureMonitor = [NSEvent
        addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                     handler:^NSEvent *(NSEvent *event) {
        MFLMenuDelegate *strongSelf = weakSelf;
        if (strongSelf == nil || !strongSelf.keyboardCapturing) {
            return event;
        }
        if (event.keyCode == 53) { /* Esc cancels recording */
            strongSelf.keyboardCapturing = NO;
            [strongSelf stopKeyboardCaptureMonitor];
            [strongSelf updateInterface];
            return nil;
        }
        UInt32 modifiers = MFLMenuCarbonModifiers(event);
        NSString *display = MFLMenuKeyboardDisplay(event, modifiers);
        if (display.length == 0) {
            return event;
        }
        strongSelf.keyboardLabel.stringValue =
            [@"键盘：" stringByAppendingString:display];
        [strongSelf sendControlCommand:@{
            @"cmd": @"set_binding",
            @"keyboard": display,
            @"keyboard_code": @(event.keyCode),
            @"keyboard_mods": @(modifiers),
        }];
        strongSelf.keyboardCapturing = NO;
        [strongSelf stopKeyboardCaptureMonitor];
        [strongSelf markShortcutConfigurationChanged];
        [strongSelf updateInterface];
        return nil;
    }];
}

- (void)toggleKeyboardCapture:(id)sender {
    (void)sender;
    if (!self.gameLoaded || !self.keyboardShortcutEnabled) return;
    self.keyboardCapturing = !self.keyboardCapturing;
    [self markCaptureConfigurationChanged];
    if (self.keyboardCapturing) {
        [self startKeyboardCaptureMonitor];
    } else {
        [self stopKeyboardCaptureMonitor];
    }
    [self updateInterface];
}

- (void)toggleDiagnostics:(id)sender {
    (void)sender;
    self.diagnosticsEnabled =
        self.diagnosticsCheckbox.state == NSControlStateValueOn;
    self.diagnosticsConfigPending = YES;
    self.pendingDiagnostics = self.diagnosticsEnabled;
    self.diagnosticsPendingDeadline =
        [NSDate timeIntervalSinceReferenceDate] + 3.0;
    [self sendControlCommand:@{
        @"cmd": @"set_diagnostics",
        @"enabled": @(self.diagnosticsEnabled),
    }];
}

- (void)openDiagnostics:(id)sender {
    (void)sender;
    char directory[MFL_CONTROL_PATH_LENGTH];
    if (!MFLDiagnosticsDirectoryPath(directory, sizeof(directory))) {
        NSBeep();
        return;
    }
    NSString *folder = [NSString stringWithUTF8String:directory];
    [[NSFileManager defaultManager]
        createDirectoryAtPath:folder
  withIntermediateDirectories:YES
                   attributes:nil
                        error:NULL];
    [[NSWorkspace sharedWorkspace]
        openURL:[NSURL fileURLWithPath:folder]];
}

- (void)toggleGamepadCapture:(id)sender {
    (void)sender;
    char requestPath[MFL_CONTROL_PATH_LENGTH];
    if (!MFLGamepadCaptureRequestPath(
            requestPath,
            sizeof(requestPath)
        )) {
        NSBeep();
        return;
    }
    self.gamepadCapturing = !self.gamepadCapturing;
    [self markCaptureConfigurationChanged];
    [self sendControlCommand:@{
        @"cmd": @"capture",
        @"start": @(self.gamepadCapturing),
    }];
    [self updateInterface];
}

- (void)clearGamepadShortcut:(id)sender {
    (void)sender;
    self.gamepadLabel.stringValue = @"手柄：(none)";
    [self markShortcutConfigurationChanged];
    [self sendControlCommand:@{@"cmd": @"set_binding",
                               @"gamepad": @"(none)"}];
    [self updateInterface];
}

- (void)clearKeyboardShortcut:(id)sender {
    (void)sender;
    self.keyboardLabel.stringValue = @"键盘：(none)";
    [self markShortcutConfigurationChanged];
    [self sendControlCommand:@{@"cmd": @"set_binding",
                               @"keyboard": @"(none)",
                               @"keyboard_code": @0,
                               @"keyboard_mods": @0}];
    [self updateInterface];
}

- (void)restoreDefaults:(id)sender {
    (void)sender;
    _selectedFPS = 10.0;
    self.targetFPS = 0.0;
    self.behaviorMode = 0;
    self.longHoldEnabled = YES;
    _maxDurationMS = 200.0;
    _longDurationMS = 200.0;
    self.keyboardCapturing = NO;
    self.gamepadCapturing = NO;
    self.keyboardShortcutEnabled = NO;
    self.gamepadShortcutEnabled = NO;
    self.keyboardPermissionWarning = NO;
    self.diagnosticsEnabled = NO;
    self.keyboardLabel.stringValue = @"键盘：(none)";
    self.gamepadLabel.stringValue = @"手柄：(none)";
    [self markTargetConfigurationChanged];
    [self markBehaviorConfigurationChanged];
    [self markCaptureConfigurationChanged];
    [self markShortcutConfigurationChanged];
    [self markShortcutListenerConfigurationChanged];

    [self sendControlCommand:@{@"cmd": @"set_target", @"fps": @0}];
    [self sendControlCommand:@{@"cmd": @"set_selected", @"fps": @10}];
    [self sendControlCommand:@{
        @"cmd": @"set_behavior",
        @"mode": @0,
        @"max_ms": @200,
        @"long": @YES,
        @"long_ms": @200,
    }];
    [self sendControlCommand:@{@"cmd": @"set_binding",
                               @"keyboard": @"(none)",
                               @"keyboard_code": @0,
                               @"keyboard_mods": @0}];
    [self sendControlCommand:@{@"cmd": @"set_keyboard_enabled",
                               @"enabled": @NO}];
    [self sendControlCommand:@{@"cmd": @"set_binding",
                               @"gamepad": @"(none)"}];
    [self sendControlCommand:@{@"cmd": @"set_gamepad_enabled",
                               @"enabled": @NO}];
    [self sendControlCommand:@{@"cmd": @"set_diagnostics",
                               @"enabled": @NO}];
    [self updateInterface];
}

- (void)quitApplication:(id)sender {
    (void)sender;
    [NSApp terminate:nil];
}

@end

static MFLMenuDelegate *gMenuDelegate;

int main(void) {
    @autoreleasepool {
        NSApplication *application = [NSApplication sharedApplication];
        [application
            setActivationPolicy:NSApplicationActivationPolicyAccessory];
        gMenuDelegate = [[MFLMenuDelegate alloc] init];
        application.delegate = gMenuDelegate;
        [application run];
    }
    return 0;
}
