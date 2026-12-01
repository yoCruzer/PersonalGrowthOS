import XCTest
import Darwin

final class ImportantDayUITests: XCTestCase {
    private func launch(seed: Bool = false, chinese: Bool = false, denied:Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-PGOSUITesting", "-PGOSResetData", "-AppleLanguages", chinese ? "(zh-Hans)" : "(en)", "-AppleLocale", chinese ? "zh_CN" : "en_US"]
        if seed { app.launchArguments += ["-PGOSImportantDaysTest"] }
        if denied {app.launchArguments += ["-PGOSTodoReminderDeniedTest"]}
        app.launch(); return app
    }
    private func scrollTo(_ element: XCUIElement, app: XCUIApplication) {
        for _ in 0..<8 {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
        if !element.isHittable {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "Important day navigation"; shot.lifetime = .keepAlways; add(shot)
            XCTFail(app.debugDescription)
        }
    }
    private func openDays(_ app: XCUIApplication) {
        app.tabBars.buttons["Growth"].tap()
        let entry = app.buttons["growth-important-days"]
        scrollTo(entry, app: app)
        entry.tap()
    }
    private func acceptSystemOpenIfNeeded(_ app: XCUIApplication) {
        let predicate = NSPredicate(format: "label == %@ OR label == %@", "Open", "打开")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let systemOpen = springboard.buttons.matching(predicate).firstMatch
        if systemOpen.waitForExistence(timeout: 5) { systemOpen.tap() }
        else {
            let open = app.buttons.matching(predicate).firstMatch
            if open.waitForExistence(timeout: 2) { open.tap() }
        }
    }
    func testMinimalCreateWriteRelatedEntryAndRelaunch() {
        let app = launch(denied:true)
        openDays(app)
        XCTAssertTrue(app.otherElements["important-days-list"].waitForExistence(timeout: 5) || app.navigationBars["Important Days"].exists)
        app.buttons["important-day-add"].tap()
        let title = app.textFields["important-day-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5)); title.tap(); title.typeText("A synthetic day")
        let more=app.buttons["More settings"];scrollTo(more,app:app);more.tap()
        let onDay=app.switches["On the day"]
        func revealWholeReminder() {
            for _ in 0..<20 {
                let top=app.navigationBars.firstMatch.frame.maxY+8
                let bottom=app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY-8:app.frame.maxY-40
                if onDay.exists,onDay.frame.minY >= top,onDay.frame.maxY <= bottom,onDay.isHittable {break}
                let down=onDay.exists && onDay.frame.minY < top
                app.coordinate(withNormalizedOffset:CGVector(dx:0.06,dy:down ? 0.35:0.50)).press(forDuration:0,
                    thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.06,dy:down ? 0.45:0.35)))
            }
            XCTAssertTrue(onDay.isHittable,app.debugDescription)
            XCTAssertGreaterThanOrEqual(onDay.frame.minY,app.navigationBars.firstMatch.frame.maxY+8)
            if app.keyboards.firstMatch.exists {XCTAssertLessThanOrEqual(onDay.frame.maxY,app.keyboards.firstMatch.frame.minY-8)}
        }
        revealWholeReminder()
        let reminderShot=XCTAttachment(screenshot:app.screenshot());reminderShot.name="System-ImportantDay-reminder-fully-visible";reminderShot.lifetime = .keepAlways;add(reminderShot)
        onDay.coordinate(withNormalizedOffset:CGVector(dx:0.9,dy:0.5)).tap()
        XCTAssertTrue(app.navigationBars["Add Important Day"].exists)
        revealWholeReminder()
        XCTAssertEqual(onDay.value as? String,"1")
        XCTAssertTrue(app.buttons["important-day-save"].isEnabled); app.buttons["important-day-save"].tap()
        let acknowledge=app.buttons["Got it"];XCTAssertTrue(acknowledge.waitForExistence(timeout:5));acknowledge.tap()
        XCTAssertFalse(app.otherElements["important-day-save-feedback"].exists)
        app.staticTexts["A synthetic day"].firstMatch.tap()
        app.buttons["important-day-write"].tap()
        let body = app.textViews["capture-body"]
        XCTAssertTrue(body.waitForExistence(timeout: 5)); body.tap(); body.typeText("A related entry written today")
        app.buttons["capture-save"].tap()
        XCTAssertTrue(app.staticTexts["A related entry written today"].waitForExistence(timeout: 5))
        app.terminate(); app.launchArguments.removeAll { $0 == "-PGOSResetData" }; app.launch()
        app.tabBars.buttons["Timeline"].tap()
        XCTAssertTrue(app.staticTexts["A related entry written today"].waitForExistence(timeout: 5))
        app.staticTexts["A related entry written today"].tap()
        let link = app.staticTexts["A synthetic day"].firstMatch; scrollTo(link, app: app); link.tap()
        XCTAssertTrue(app.buttons["important-day-write"].waitForExistence(timeout: 5))
    }
    func testExplicitPastLunarPeriodSavesActualCivilDateAndFiltersAfterRelaunch() {
        let app = launch(seed: true)
        openDays(app)
        app.staticTexts["Synthetic lunar birthday · 合成农历生日"].firstMatch.tap()
        let toggle = app.switches["important-day-explicit-period"]; scrollTo(toggle, app: app)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let wheel = app.pickerWheels.firstMatch
        XCTAssertTrue(wheel.waitForExistence(timeout: 5)); wheel.adjust(toPickerWheelValue: "2024")
        XCTAssertTrue(app.staticTexts["Selected date: 2024-02-10"].exists)
        let write = app.buttons["important-day-write"]; scrollTo(write, app: app); write.tap()
        let body = app.textViews["capture-body"]; body.tap(); body.typeText("Explicit 2024 lunar anniversary memory")
        app.buttons["capture-save"].tap()
        app.terminate(); app.launchArguments.removeAll { $0 == "-PGOSResetData" }; app.launch()
        openDays(app)
        app.staticTexts["Synthetic lunar birthday · 合成农历生日"].firstMatch.tap()
        let period = app.buttons["important-day-period-filter"]; scrollTo(period, app: app); period.tap()
        app.buttons["General entries"].firstMatch.tap()
        let memory = app.staticTexts["Explicit 2024 lunar anniversary memory"]
        XCTAssertFalse(memory.exists)
        period.tap(); app.buttons["2024-02-10"].firstMatch.tap()
        XCTAssertTrue(memory.exists)
    }
    func testEditingPresetResetsExplicitPeriodBeforeWritingNewEntry() {
        let app = launch(seed: true)
        openDays(app)
        app.staticTexts["Synthetic lunar birthday · 合成农历生日"].firstMatch.tap()
        let toggle = app.switches["important-day-explicit-period"]; scrollTo(toggle, app: app)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        app.pickerWheels.firstMatch.adjust(toPickerWheelValue: "2024")
        let edit = app.buttons["Edit Important Day"]; scrollTo(edit, app: app); edit.tap()
        XCTAssertFalse(app.buttons["Use the date in the selected calendar"].exists)
        XCTAssertTrue(app.buttons["important-day-save"].isEnabled)
        app.buttons["important-day-preset"].tap(); app.buttons["Remember a beginning"].tap()
        XCTAssertTrue(app.buttons["important-day-save"].isEnabled)
        app.buttons["important-day-save"].tap()
        for _ in 0..<6 { app.swipeDown() }
        XCTAssertFalse(app.switches["important-day-explicit-period"].exists)
        let write = app.buttons["important-day-write"]; scrollTo(write, app: app); write.tap()
        let body = app.textViews["capture-body"]; body.tap(); body.typeText("General memory after preset edit")
        app.buttons["capture-save"].tap()
        let memory = app.staticTexts["General memory after preset edit"]; scrollTo(memory, app: app)
        XCTAssertTrue(memory.exists)
        XCTAssertFalse(app.buttons["important-day-period-filter"].exists)
    }
    func testOldEntryCreationRequiresActualOccurrenceConfirmation() {
        let app = launch(seed: true)
        app.tabBars.buttons["Timeline"].tap(); app.staticTexts["Synthetic memory"].firstMatch.tap()
        let create = app.buttons["entry-create-important-day"]; scrollTo(create, app: app); create.tap()
        XCTAssertTrue(app.textFields["important-day-title"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["important-day-save"].isEnabled)
        app.navigationBars["Add Important Day"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Add Important Day"].waitForNonExistence(timeout: 5))
        create.tap()
        let confirm = app.switches["important-day-confirm-occurrence"]; scrollTo(confirm, app: app); confirm.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(confirm.value as? String, "1")
        XCTAssertTrue(app.buttons["important-day-save"].isEnabled)
        app.buttons["important-day-save"].tap()
        XCTAssertTrue(app.buttons["entry-create-important-day"].waitForExistence(timeout: 5))
    }
    func testWidgetRoutePreservesRecordDraftAndQueuesBehindAnExistingEditor() {
        let app = launch(seed: true)
        app.tabBars.buttons["Record"].tap()
        let body = app.textViews["capture-body"]; body.tap(); body.typeText("Record draft survives widget route")
        print("PGOS_ROUTE_UI_READY_1"); fflush(stdout)
        acceptSystemOpenIfNeeded(app)
        XCTAssertTrue(app.buttons["important-day-write"].waitForExistence(timeout: 30))
        app.navigationBars.buttons["Done"].firstMatch.tap()
        XCTAssertEqual(body.value as? String, "Record draft survives widget route")
        openDays(app)
        app.buttons["important-day-add"].tap()
        let title = app.textFields["important-day-title"]; title.tap(); title.typeText("Unfinished day editor")
        print("PGOS_ROUTE_UI_READY_2"); fflush(stdout)
        acceptSystemOpenIfNeeded(app)
        XCTAssertTrue(app.staticTexts["important-day-editor-route-queued"].waitForExistence(timeout: 30))
        XCTAssertTrue(title.exists); XCTAssertEqual(title.value as? String, "Unfinished day editor")
        XCTAssertFalse(app.staticTexts["Day unavailable"].exists)
        app.buttons["Cancel"].firstMatch.tap()
        app.alerts.buttons["Discard"].tap()
        let pending = app.buttons["important-day-pending-route"]
        XCTAssertTrue(pending.waitForExistence(timeout: 5)); pending.tap()
        XCTAssertTrue(app.staticTexts["Day unavailable"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["This day was removed, archived or is no longer authorized for desktop display."].exists)
        app.navigationBars.buttons["Done"].firstMatch.tap()
        app.tabBars.buttons["Record"].tap(); XCTAssertEqual(body.value as? String, "Record draft survives widget route")
    }
    func testExternalURLColdLaunchAndStartupFailureRetainsRouteUntilSafeRetry() {
        let app = launch(seed: true)
        app.terminate()
        print("PGOS_ROUTE_UI_READY_3"); fflush(stdout)
        acceptSystemOpenIfNeeded(app)
        // Cold launch uses system locale and standard startup, including unsigned App Group warnings.
        let later = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Keep for Later", "保留稍后处理")).firstMatch
        if later.waitForExistence(timeout: 5) { later.tap() }
        let pending = app.buttons["important-day-pending-route"]
        if pending.waitForExistence(timeout: 3) { pending.tap() }
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@ OR label == %@", "Day unavailable", "日子暂不可用")).firstMatch.waitForExistence(timeout: 30))
        app.terminate()
        app.launchArguments += ["-PGOSStartupFailureTest"]
        app.launch()
        let diagnostic = app.staticTexts["startup-diagnostic"]
        XCTAssertTrue(diagnostic.waitForExistence(timeout: 10))
        print("PGOS_ROUTE_UI_READY_4"); fflush(stdout)
        acceptSystemOpenIfNeeded(app)
        XCTAssertTrue(diagnostic.exists)
        XCTAssertFalse(app.buttons["important-day-write"].exists)
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        app.buttons["startup-retry"].tap()
        XCTAssertTrue(app.buttons["important-day-write"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Synthetic trip · 合成旅行"].exists)
    }
    func testChineseDarkLargeTextShowsDaysAndPresets() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-PGOSUITesting", "-PGOSResetData", "-PGOSImportantDaysTest", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-AppleInterfaceStyle", "Dark", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        app.tabBars.buttons["成长"].tap()
        let days = app.buttons["growth-important-days"]; scrollTo(days, app: app); days.tap()
        XCTAssertTrue(app.navigationBars["重要日子"].waitForExistence(timeout: 5))
        app.buttons["important-day-add"].tap()
        XCTAssertTrue(app.textFields["important-day-title"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["期待某一天"].exists)
        app.swipeUp()
        XCTAssertTrue(app.pickerWheels.firstMatch.exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot()); screenshot.name = "important-day-zh-dark-AXXXL"; screenshot.lifetime = .keepAlways; add(screenshot)
    }
}
