import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts

Flickable {
    id: root
    required property var shell
    required property var theme
    required property real heightBudget
    readonly property var agenda: shell.agenda
    readonly property string selectedKey: agenda.dayKey(agenda.selectedDate)
    readonly property string nextKey: agenda.dayKey(agenda.nextDate)
    readonly property string todayKey: agenda.dayKey(shell.clock.date)
    readonly property bool showSidebar: agenda.configured
    readonly property bool showClocks: agenda.clocks.length > 0
    readonly property bool showCalendarWarning: agenda.unavailable && (agenda.eventsOn(selectedKey).length > 0 || agenda.eventsOn(nextKey).length > 0)
    property bool yearMode: shell.fixture && shell.fixtureData.calendarYearMode !== undefined ? !!shell.fixtureData.calendarYearMode : true
    property date activeMonth: new Date(agenda.selectedDate.getFullYear(), agenda.selectedDate.getMonth(), 1)
    readonly property int monthColumns: 3
    readonly property int monthRows: Math.ceil(agenda.monthCount / monthColumns)
    readonly property int cardGap: 12
    readonly property int cardPadding: 12
    readonly property real clocksAllowance: showClocks ? clocksBar.implicitHeight + 14 : 0
    readonly property real mainHeightBudget: Math.max(240, root.heightBudget - clocksAllowance)
    readonly property real gridHeightBudget: Math.max(240, mainHeightBudget - 54)
    readonly property real monthScale: Math.max(0.5, Math.min(1,
        gridHeightBudget / (310 * monthRows + cardGap * (monthRows - 1))))
    readonly property int monthGap: Math.floor(cardGap * monthScale)
    readonly property int monthPadding: Math.floor(cardPadding * monthScale)
    readonly property int cardRadius: Math.max(14, Math.round(22 * monthScale))
    readonly property int daySpacing: Math.max(1, Math.floor(2 * monthScale))
    readonly property int monthHeadingHeight: Math.floor(34 * monthScale)
    readonly property int weekdayHeight: Math.floor(22 * monthScale)
    readonly property int monthHeadingSpacing: Math.floor(6 * monthScale)
    readonly property int preferredGridWidth: 286 * monthColumns + monthGap * (monthColumns - 1)
    readonly property int minimumGridWidth: 211 * monthColumns + monthGap * (monthColumns - 1)
    readonly property int desiredWidth: yearMode
        ? ((showSidebar ? preferredGridWidth + 16 + 420 : preferredGridWidth) + 40)
        : (showSidebar ? 1160 : 640)
    readonly property real leftWidth: showSidebar
        ? (yearMode
            ? Math.max(minimumGridWidth, Math.min(preferredGridWidth, width - 16 - 360))
            : Math.round((width - 16) * 0.55))
        : width
    readonly property real mainHeight: yearMode ? yearCol.implicitHeight : monthCard.implicitHeight
    readonly property real panelHeight: Math.min(root.heightBudget, mainHeight + clocksAllowance)
    property date transitionStart: agenda.rangeStart
    property int monthDirection: 0
    property real monthProgress: 0
    property var pendingMoves: []
    property date singleFromMonth: activeMonth
    property int singleDirection: 0
    property real singleProgress: 0
    property var singlePendingMoves: []
    property bool suppressCellBehavior: false
    property Item hoveredEvent: null
    readonly property var hoveredSpan: {
        if (!hoveredEvent) return null;
        const event = hoveredEvent.modelData;
        const start = new Date(event.start).getTime();
        const end = new Date(event.end).getTime();
        return {start: start, end: Math.max(end, start + 1), uid: seriesUid(event), calendarId: event.calendarId};
    }

    implicitHeight: panelHeight
    contentWidth: width
    contentHeight: outerCol.implicitHeight
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar {}
    PillWheel { flickable: root }

    onSelectedKeyChanged: {
        hoveredEvent = null;
        eventsFlick.contentY = 0;
    }
    onEnabledChanged: {
        if (!enabled) {
            hoveredEvent = null;
            pendingMoves = [];
            singlePendingMoves = [];
        }
    }

    function ensureMonthLoaded(monthFirst) {
        const start = agenda.rangeStart;
        const end = agenda.monthOffset(start, agenda.monthCount);
        if (monthFirst < start || monthFirst >= end)
            agenda.rangeStart = new Date(monthFirst.getFullYear(), 0, 1);
    }

    function moveMonth(direction) {
        if (monthDirection) {
            pendingMoves.push(direction);
            return;
        }
        hoveredEvent = null;
        transitionStart = agenda.rangeStart;
        monthDirection = direction;
        agenda.rangeStart = agenda.monthOffset(transitionStart, direction);
        monthTransition.start();
    }

    function stepSingleMonth(delta) {
        if (singleDirection) {
            singlePendingMoves.push(delta);
            return;
        }
        hoveredEvent = null;
        const next = agenda.monthOffset(activeMonth, delta);
        singleFromMonth = activeMonth;
        activeMonth = next;
        singleDirection = delta > 0 ? 1 : -1;
        ensureMonthLoaded(next);
        singleTransition.start();
    }

    function slideSingleTo(targetMonth) {
        if (targetMonth.getFullYear() === activeMonth.getFullYear() && targetMonth.getMonth() === activeMonth.getMonth())
            return;
        singleTransition.stop();
        singlePendingMoves = [];
        singleFromMonth = activeMonth;
        singleDirection = targetMonth > activeMonth ? 1 : -1;
        activeMonth = targetMonth;
        ensureMonthLoaded(targetMonth);
        singleTransition.start();
    }

    function goToday() {
        hoveredEvent = null;
        const now = shell.clock.date;
        const nowMonth = new Date(now.getFullYear(), now.getMonth(), 1);
        if (yearMode) {
            pendingMoves = [];
            const targetStart = new Date(now.getFullYear(), 0, 1);
            const diff = (targetStart.getFullYear() - agenda.rangeStart.getFullYear()) * 12
                + (targetStart.getMonth() - agenda.rangeStart.getMonth());
            if (Math.abs(diff) === 1 && !monthDirection) {
                moveMonth(diff);
            } else {
                monthTransition.stop();
                monthProgress = 0;
                monthDirection = 0;
                agenda.rangeStart = targetStart;
            }
            activeMonth = nowMonth;
        } else {
            slideSingleTo(nowMonth);
        }
        agenda.selectDate(now);
    }

    function selectDay(date) {
        if (yearMode) {
            const start = agenda.rangeStart;
            if (date < start) moveMonth(-1);
            else if (date >= agenda.monthOffset(start, agenda.monthCount)) moveMonth(1);
            activeMonth = new Date(date.getFullYear(), date.getMonth(), 1);
        } else {
            const targetMonth = new Date(date.getFullYear(), date.getMonth(), 1);
            if (targetMonth.getFullYear() !== activeMonth.getFullYear() || targetMonth.getMonth() !== activeMonth.getMonth())
                slideSingleTo(targetMonth);
            ensureMonthLoaded(targetMonth);
        }
        agenda.selectDate(date);
    }

    function openMonth(first) {
        hoveredEvent = null;
        singleTransition.stop();
        singleProgress = 0;
        singleDirection = 0;
        singlePendingMoves = [];
        activeMonth = new Date(first.getFullYear(), first.getMonth(), 1);
        ensureMonthLoaded(activeMonth);
        yearMode = false;
    }

    function toggleYearMode() {
        hoveredEvent = null;
        if (yearMode) {
            singleTransition.stop();
            singleProgress = 0;
            singleDirection = 0;
            singlePendingMoves = [];
            activeMonth = new Date(agenda.selectedDate.getFullYear(), agenda.selectedDate.getMonth(), 1);
            yearMode = false;
        } else {
            ensureMonthLoaded(activeMonth);
            yearMode = true;
        }
    }

    function rangeHeading() {
        const first = agenda.rangeStart;
        const last = agenda.monthOffset(first, agenda.monthCount - 1);
        return first.getFullYear() === last.getFullYear()
            ? String(first.getFullYear())
            : first.getFullYear() + " – " + last.getFullYear();
    }

    function monthDays(first) {
        const start = (first.getDay() + 6) % 7;
        return Array.from({length: 42}, (_, i) => new Date(first.getFullYear(), first.getMonth(), 1 - start + i));
    }

    NumberAnimation {
        id: monthTransition
        target: root; property: "monthProgress"
        from: 0; to: 1; duration: 220; easing.type: Easing.InOutCubic
        onFinished: {
            root.suppressCellBehavior = true;
            root.monthProgress = 0;
            root.monthDirection = 0;
            Qt.callLater(() => { root.suppressCellBehavior = false; });
            if (root.pendingMoves.length) root.moveMonth(root.pendingMoves.shift());
        }
    }

    NumberAnimation {
        id: singleTransition
        target: root; property: "singleProgress"
        from: 0; to: 1; duration: 220; easing.type: Easing.InOutCubic
        onFinished: {
            root.suppressCellBehavior = true;
            root.singleProgress = 0;
            root.singleDirection = 0;
            Qt.callLater(() => { root.suppressCellBehavior = false; });
            if (root.singlePendingMoves.length) root.stepSingleMonth(root.singlePendingMoves.shift());
        }
    }

    function isDayHighlighted(date) {
        const span = hoveredSpan;
        if (!span) return false;
        const dayStart = date.getTime();
        const nextDayStart = agenda.dayAfter(date).getTime();
        if (span.start < nextDayStart && span.end > dayStart) return true;
        if (span.uid) {
            for (const event of agenda.eventsOn(agenda.dayKey(date))) {
                if (event.calendarId === span.calendarId && seriesUid(event) === span.uid) return true;
            }
        }
        return false;
    }

    function emptyDayMessage(key) {
        if (agenda.loading && !agenda.cache[key]) return "Loading…";
        return agenda.unavailable ? "Calendar unavailable" : "No events scheduled";
    }

    function eventTime(event) {
        if (event.allDay) {
            const start = new Date(event.start);
            const end = new Date(event.end);
            const last = new Date(end.getTime() - 1);
            if (agenda.dayKey(start) === agenda.dayKey(last)) return "";
            return Qt.formatDateTime(start, "MMM d") + " – " + Qt.formatDateTime(last, "MMM d");
        }
        return Qt.formatDateTime(new Date(event.start), "hh:mm") + " – " + Qt.formatDateTime(new Date(event.end), "hh:mm");
    }

    function eventStartChip(event) {
        if (event.allDay) return "All day";
        return Qt.formatDateTime(new Date(event.start), "hh:mm");
    }

    function eventAccent(index) {
        return index % 3 === 0 ? theme.primary : index % 3 === 1 ? theme.tertiary : theme.secondaryRole;
    }

    function nextDayLabel() {
        const tomorrowKey = agenda.dayKey(agenda.dayAfter(shell.clock.date));
        if (nextKey === tomorrowKey) return "Tomorrow · " + Qt.formatDateTime(agenda.nextDate, "ddd d");
        return Qt.formatDateTime(agenda.nextDate, "ddd d MMMM");
    }

    function seriesUid(event) {
        if (!event.calendarId || typeof event.id !== "string") return "";
        const suffix = ":" + (new Date(event.start).getTime() / 1000);
        return event.id.endsWith(suffix) ? event.id.slice(0, -suffix.length) : "";
    }

    function countryFlag(country) {
        const code = (country || "").toUpperCase();
        if (!/^[A-Z]{2}$/.test(code)) return "";
        return String.fromCodePoint(0x1F1E6 + code.charCodeAt(0) - 65, 0x1F1E6 + code.charCodeAt(1) - 65);
    }

    ColumnLayout {
        id: outerCol
        width: root.width
        spacing: 14

        RowLayout {
            id: content
            Layout.fillWidth: true
            Layout.preferredHeight: root.mainHeight
            Layout.maximumHeight: root.mainHeight
            spacing: 16

            Item {
                id: leftColumn
                Layout.preferredWidth: root.leftWidth
                Layout.minimumWidth: root.leftWidth
                Layout.maximumWidth: root.leftWidth
                Layout.preferredHeight: root.mainHeight
                Layout.maximumHeight: root.mainHeight
                Layout.alignment: Qt.AlignTop

                ColumnLayout {
                    id: yearCol
                    width: parent.width
                    visible: root.yearMode
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        NavIcon {
                            size: 42
                            iconName: "chevron-left"
                            hintText: "Previous month"
                            onClicked: root.moveMonth(-1)
                        }

                        Text {
                            text: root.rangeHeading()
                            font.family: root.theme.fontFamily
                            font.features: root.theme.textFont.features
                            font.pixelSize: 30
                            font.weight: Font.Bold
                            color: root.theme.primary
                        }

                        NavIcon {
                            size: 42
                            iconName: "chevron-right"
                            hintText: "Next month"
                            onClicked: root.moveMonth(1)
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: yearTodayLbl.implicitWidth + 28
                            implicitHeight: 42
                            radius: yearTodayMouse.containsMouse ? 14 : 21
                            color: yearTodayMouse.containsMouse ? root.theme.primaryContainer : root.theme.surfaceContainerHighest
                            Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
                            Behavior on color { ColorAnimation { duration: 130 } }
                            Text {
                                id: yearTodayLbl
                                anchors.centerIn: parent
                                text: "Today"
                                font.family: root.theme.fontFamily
                                font.pixelSize: 19
                                font.weight: Font.DemiBold
                                color: yearTodayMouse.containsMouse ? root.theme.primaryContainerInk : root.theme.overviewInk
                            }
                            MouseArea {
                                id: yearTodayMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.goToday()
                            }
                        }

                        Rectangle {
                            implicitWidth: yearModeLbl.implicitWidth + 28
                            implicitHeight: 42
                            radius: yearModeMouse.containsMouse ? 14 : 21
                            color: yearModeMouse.containsMouse ? root.theme.primary : root.theme.primaryContainer
                            Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
                            Behavior on color { ColorAnimation { duration: 130 } }
                            Text {
                                id: yearModeLbl
                                anchors.centerIn: parent
                                text: "Month"
                                font.family: root.theme.fontFamily
                                font.pixelSize: 19
                                font.weight: Font.DemiBold
                                color: yearModeMouse.containsMouse ? root.theme.primaryInk : root.theme.primaryContainerInk
                            }
                            MouseArea {
                                id: yearModeMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.toggleYearMode()
                            }
                        }
                    }

                    Item {
                        id: monthGrid
                        readonly property real monthWidth: (width - root.monthGap * (root.monthColumns - 1)) / root.monthColumns
                        readonly property real columnStride: monthWidth + root.monthGap
                        readonly property int cellHeight: Math.max(Math.floor(28 * root.monthScale),
                            Math.min(Math.floor(35 * root.monthScale), Math.floor((monthWidth - 2 * root.monthPadding - 6 * root.daySpacing) / 7)))
                        readonly property int monthHeight: 2 * root.monthPadding + root.monthHeadingHeight
                            + root.monthHeadingSpacing + root.weekdayHeight + 6 * (cellHeight + root.daySpacing)
                        readonly property int rowStride: monthHeight + root.monthGap
                        Layout.fillWidth: true
                        implicitHeight: rowStride * root.monthRows - root.monthGap

                        function slotX(slot) {
                            const column = slot < 0 ? -1 : slot >= root.agenda.monthCount ? root.monthColumns : slot % root.monthColumns;
                            return column * columnStride;
                        }

                        function slotY(slot) {
                            const row = Math.max(0, Math.min(root.monthRows - 1, Math.floor(slot / root.monthColumns)));
                            return row * rowStride;
                        }

                        function fromSlot(index) { return index - (root.monthDirection < 0 ? 1 : 0); }
                        function toSlot(index) { return index - (root.monthDirection > 0 ? 1 : 0); }

                        function slidePosition(index) {
                            const from = fromSlot(index), to = toSlot(index), progress = root.monthProgress;
                            return Qt.point(Math.round(slotX(from) * (1 - progress) + slotX(to) * progress),
                                Math.round(slotY(from) * (1 - progress) + slotY(to) * progress));
                        }

                        Item {
                            anchors.fill: parent
                            clip: true

                            Item {
                                id: stationaryMonths
                                anchors.fill: parent
                                layer.enabled: root.monthDirection !== 0
                                layer.effect: MultiEffect {
                                    autoPaddingEnabled: false
                                    maskEnabled: true
                                    maskInverted: true
                                    maskSource: crossingMask
                                }
                                Repeater {
                                    id: months
                                    model: root.agenda.monthCount + 1
                                    Item {
                                        id: month
                                        required property int index
                                        readonly property bool crossesRow: index > 0 && index < root.agenda.monthCount && index % root.monthColumns === 0
                                        readonly property int edgeSlot: root.monthProgress < 0.5 ? monthGrid.fromSlot(index) : monthGrid.toSlot(index)
                                        readonly property point slidePoint: monthGrid.slidePosition(index)
                                        readonly property date first: root.agenda.monthOffset(root.monthDirection > 0 ? root.transitionStart : root.agenda.rangeStart, index)
                                        readonly property int cellHeight: monthGrid.cellHeight
                                        readonly property bool showPreviousDays: edgeSlot === 0
                                        readonly property bool showNextDays: edgeSlot === root.agenda.monthCount - 1
                                        readonly property int todayYear: root.shell.clock.date.getFullYear()
                                        readonly property int todayMonth: root.shell.clock.date.getMonth()
                                        readonly property bool isCurrentMonth: first.getFullYear() === todayYear && first.getMonth() === todayMonth
                                        readonly property bool isPastMonth: first.getFullYear() < todayYear || (first.getFullYear() === todayYear && first.getMonth() < todayMonth)
                                        readonly property int dayFontSize: Math.max(12, Math.min(18, Math.round(cellHeight * 0.50)))
                                        readonly property int dotSize: Math.max(3, Math.min(5, Math.floor(cellHeight / 8)))
                                        readonly property var days: root.monthDays(first)
                                        parent: root.monthDirection && crossesRow ? crossingMonths : stationaryMonths
                                        x: slidePoint.x
                                        y: slidePoint.y
                                        width: monthGrid.monthWidth
                                        height: monthGrid.monthHeight
                                        visible: x < monthGrid.width && x + width > 0
                                        enabled: !root.monthDirection
                                        opacity: month.isPastMonth ? 0.72 : 1

                                        Rectangle {
                                            anchors.fill: parent
                                            radius: root.cardRadius
                                            color: month.isCurrentMonth ? root.theme.primaryContainer : root.theme.surfaceContainerHigh
                                        }

                                        ColumnLayout {
                                            anchors { fill: parent; margins: root.monthPadding }
                                            spacing: root.monthHeadingSpacing

                                            Rectangle {
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: root.monthHeadingHeight
                                                radius: 10
                                                color: miniTitleMouse.containsMouse ? Qt.alpha(root.theme.overviewInk, 0.1) : "transparent"

                                                RowLayout {
                                                    anchors { fill: parent; leftMargin: 6; rightMargin: 6 }
                                                    Text {
                                                        text: Qt.formatDateTime(month.first, "MMMM yyyy")
                                                        font.family: root.theme.fontFamily
                                                        font.features: root.theme.textFont.features
                                                        font.pixelSize: Math.max(14, Math.round(19 * root.monthScale))
                                                        font.weight: Font.Bold
                                                        color: month.isCurrentMonth ? root.theme.primary : root.theme.overviewInk
                                                    }
                                                    Item { Layout.fillWidth: true }
                                                    Text {
                                                        visible: miniTitleMouse.containsMouse
                                                        text: "↗"
                                                        font.family: root.theme.fontFamily
                                                        font.pixelSize: Math.max(13, Math.round(16 * root.monthScale))
                                                        color: root.theme.primary
                                                    }
                                                }

                                                MouseArea {
                                                    id: miniTitleMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: root.openMonth(month.first)
                                                }
                                            }

                                            GridLayout {
                                                Layout.fillWidth: true
                                                columns: 7
                                                columnSpacing: root.daySpacing
                                                rowSpacing: root.daySpacing
                                                uniformCellWidths: true

                                                Repeater {
                                                    model: ["M", "T", "W", "T", "F", "S", "S"]
                                                    Text {
                                                        required property int index
                                                        required property string modelData
                                                        Layout.fillWidth: true
                                                        Layout.preferredHeight: root.weekdayHeight
                                                        horizontalAlignment: Text.AlignHCenter
                                                        verticalAlignment: Text.AlignVCenter
                                                        text: modelData
                                                        font.family: root.theme.fontFamily
                                                        font.pixelSize: Math.max(11, month.dayFontSize - 2)
                                                        font.weight: Font.DemiBold
                                                        color: index >= 5 ? root.theme.tertiary : Qt.alpha(root.theme.overviewSecondary, 0.72)
                                                    }
                                                }

                                                Repeater {
                                                    model: month.days
                                                    Item {
                                                        id: day
                                                        required property int index
                                                        required property date modelData
                                                        readonly property string key: root.agenda.dayKey(modelData)
                                                        readonly property bool inMonth: modelData.getMonth() === month.first.getMonth()
                                                        readonly property bool shown: inMonth || (modelData < month.first ? month.showPreviousDays : month.showNextDays)
                                                        readonly property bool isToday: inMonth && key === root.todayKey
                                                        readonly property bool isSelected: inMonth && key === root.selectedKey
                                                        readonly property bool isSpan: inMonth && root.isDayHighlighted(modelData)
                                                        readonly property int eventCount: inMonth ? root.agenda.eventsOn(key).length : 0
                                                        Layout.fillWidth: true
                                                        Layout.preferredHeight: month.cellHeight
                                                        opacity: shown ? (inMonth ? 1 : 0.35) : 0
                                                        enabled: shown
                                                        Accessible.ignored: !shown

                                                        Rectangle {
                                                            anchors.centerIn: parent
                                                            width: Math.min(parent.width, month.cellHeight)
                                                            height: width
                                                            radius: day.isSelected || day.isSpan ? Math.round(width * 0.3) : width / 2
                                                            color: day.isSelected ? root.theme.primary
                                                                : day.isSpan ? root.theme.secondaryRole
                                                                : dayHover.hovered ? Qt.alpha(root.theme.overviewInk, 0.14)
                                                                : "transparent"
                                                            border.width: day.isToday && !day.isSelected ? 1.5 : 0
                                                            border.color: root.theme.primary
                                                            Behavior on radius {
                                                                enabled: !root.monthDirection && !root.suppressCellBehavior
                                                                NumberAnimation { duration: 180; easing.type: Easing.OutBack }
                                                            }
                                                            Behavior on color {
                                                                enabled: !root.monthDirection && !root.suppressCellBehavior
                                                                ColorAnimation { duration: 120 }
                                                            }
                                                        }

                                                        Column {
                                                            anchors.centerIn: parent
                                                            spacing: 1

                                                            Text {
                                                                anchors.horizontalCenter: parent.horizontalCenter
                                                                text: day.modelData.getDate()
                                                                font.family: root.theme.fontFamily
                                                                font.features: root.theme.textFont.features
                                                                font.pixelSize: month.dayFontSize
                                                                font.weight: day.isSelected || day.isToday || day.eventCount > 0 ? Font.Bold : Font.Normal
                                                                color: day.isSelected ? root.theme.primaryInk
                                                                    : day.isSpan ? root.theme.secondaryInk
                                                                    : day.isToday ? root.theme.primary
                                                                    : month.isCurrentMonth ? root.theme.primaryContainerInk
                                                                    : root.theme.overviewInk
                                                            }

                                                            Row {
                                                                anchors.horizontalCenter: parent.horizontalCenter
                                                                height: month.dotSize
                                                                spacing: 2
                                                                Repeater {
                                                                    model: day.eventCount < 4 ? day.eventCount : 0
                                                                    Rectangle {
                                                                        required property int index
                                                                        width: month.dotSize
                                                                        height: month.dotSize
                                                                        radius: width / 2
                                                                        color: day.isSelected ? root.theme.primaryInk
                                                                            : day.isSpan ? root.theme.secondaryInk
                                                                            : index % 2 === 0 ? root.theme.tertiary : root.theme.secondaryRole
                                                                    }
                                                                }
                                                                Rectangle {
                                                                    visible: day.eventCount >= 4
                                                                    width: month.dotSize * 3
                                                                    height: month.dotSize
                                                                    radius: height / 2
                                                                    color: day.isSelected ? root.theme.primaryInk
                                                                        : day.isSpan ? root.theme.secondaryInk
                                                                        : root.theme.tertiary
                                                                }
                                                            }
                                                        }

                                                        HoverHandler { id: dayHover; cursorShape: Qt.PointingHandCursor }
                                                        TapHandler { onTapped: root.selectDay(day.modelData) }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            Item {
                                id: crossingMask
                                anchors.fill: parent
                                visible: false
                                layer.enabled: root.monthDirection !== 0
                                Repeater {
                                    model: root.monthRows - 1
                                    Rectangle {
                                        required property int index
                                        readonly property point slidePoint: monthGrid.slidePosition((index + 1) * root.monthColumns)
                                        x: slidePoint.x - root.daySpacing
                                        y: slidePoint.y - root.daySpacing
                                        width: monthGrid.monthWidth + 2 * root.daySpacing
                                        height: monthGrid.monthHeight + 2 * root.daySpacing
                                        radius: root.cardRadius + root.daySpacing
                                        color: "white"
                                    }
                                }
                            }

                            Item { id: crossingMonths; anchors.fill: parent }
                        }
                    }
                }

                Rectangle {
                    id: monthCard
                    width: parent.width
                    height: implicitHeight
                    visible: !root.yearMode
                    implicitHeight: monthCol.implicitHeight + 40
                    radius: root.theme.overviewTileRadius
                    color: root.theme.surfaceContainerHigh

                    ColumnLayout {
                        id: monthCol
                        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 20 }
                        spacing: 12

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Row {
                                spacing: 8
                                Text {
                                    text: Qt.formatDateTime(root.activeMonth, "MMMM")
                                    font.family: root.theme.fontFamily
                                    font.pixelSize: 32
                                    font.weight: Font.Bold
                                    color: root.theme.overviewInk
                                }
                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: yearHeadingText.implicitWidth + 18
                                    height: 42
                                    radius: yearHeadingMouse.containsMouse ? 14 : 21
                                    color: yearHeadingMouse.containsMouse ? root.theme.primaryContainer : root.theme.surfaceContainerHigh
                                    Behavior on color { ColorAnimation { duration: 140 } }
                                    Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
                                    Text {
                                        id: yearHeadingText
                                        anchors.centerIn: parent
                                        text: Qt.formatDateTime(root.activeMonth, "yyyy")
                                        font.family: root.theme.fontFamily
                                        font.features: root.theme.textFont.features
                                        font.pixelSize: 30
                                        font.weight: Font.DemiBold
                                        color: yearHeadingMouse.containsMouse ? root.theme.primaryContainerInk : root.theme.primary
                                    }
                                    MouseArea {
                                        id: yearHeadingMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.toggleYearMode()
                                    }
                                }
                            }

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                implicitWidth: monthTodayLbl.implicitWidth + 28
                                implicitHeight: 42
                                radius: monthTodayMouse.containsMouse ? 14 : 21
                                color: monthTodayMouse.containsMouse ? root.theme.primaryContainer : root.theme.surfaceContainerHighest
                                Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
                                Behavior on color { ColorAnimation { duration: 130 } }
                                Text {
                                    id: monthTodayLbl
                                    anchors.centerIn: parent
                                    text: "Today"
                                    font.family: root.theme.fontFamily
                                    font.pixelSize: 19
                                    font.weight: Font.DemiBold
                                    color: monthTodayMouse.containsMouse ? root.theme.primaryContainerInk : root.theme.overviewInk
                                }
                                MouseArea {
                                    id: monthTodayMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.goToday()
                                }
                            }

                            Rectangle {
                                implicitWidth: monthYearLbl.implicitWidth + 28
                                implicitHeight: 42
                                radius: monthYearMouse.containsMouse ? 14 : 21
                                color: monthYearMouse.containsMouse ? root.theme.primary : root.theme.primaryContainer
                                Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
                                Behavior on color { ColorAnimation { duration: 130 } }
                                Text {
                                    id: monthYearLbl
                                    anchors.centerIn: parent
                                    text: "Year"
                                    font.family: root.theme.fontFamily
                                    font.pixelSize: 19
                                    font.weight: Font.DemiBold
                                    color: monthYearMouse.containsMouse ? root.theme.primaryInk : root.theme.primaryContainerInk
                                }
                                MouseArea {
                                    id: monthYearMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.toggleYearMode()
                                }
                            }

                            NavIcon {
                                size: 42
                                iconName: "chevron-left"
                                hintText: "Previous month"
                                onClicked: root.stepSingleMonth(-1)
                            }

                            NavIcon {
                                size: 42
                                iconName: "chevron-right"
                                hintText: "Next month"
                                onClicked: root.stepSingleMonth(1)
                            }
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            columns: 7
                            columnSpacing: 4
                            uniformCellWidths: true

                            Repeater {
                                model: ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]
                                Text {
                                    required property int index
                                    required property string modelData
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 32
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: modelData
                                    font.family: root.theme.fontFamily
                                    font.pixelSize: 20
                                    font.weight: Font.DemiBold
                                    color: index >= 5 ? root.theme.tertiary : root.theme.overviewSecondary
                                }
                            }
                        }

                        Item {
                            id: singleClip
                            Layout.fillWidth: true
                            implicitHeight: 6 * 64 + 5 * 6
                            clip: true

                            Repeater {
                                model: 2
                                GridLayout {
                                    id: singleSlide
                                    required property int index
                                    readonly property bool isIncoming: index === 1
                                    readonly property date slideMonth: root.singleDirection === 0
                                        ? root.activeMonth
                                        : (isIncoming ? root.activeMonth : root.singleFromMonth)
                                    readonly property real stride: singleClip.width + 16
                                    visible: !isIncoming || root.singleDirection !== 0
                                    width: singleClip.width
                                    height: singleClip.height
                                    x: root.singleDirection === 0 ? 0
                                        : Math.round((isIncoming
                                            ? root.singleDirection * (1 - root.singleProgress)
                                            : -root.singleDirection * root.singleProgress) * stride)
                                    columns: 7
                                    columnSpacing: 4
                                    rowSpacing: 6
                                    uniformCellWidths: true

                                    Repeater {
                                        model: singleSlide.visible ? root.monthDays(singleSlide.slideMonth) : []
                                        Item {
                                            id: dayCell
                                            required property int index
                                            required property date modelData
                                            readonly property string key: root.agenda.dayKey(modelData)
                                            readonly property bool inMonth: modelData.getMonth() === singleSlide.slideMonth.getMonth()
                                            readonly property bool isWeekend: (index % 7) >= 5
                                            readonly property bool isToday: key === root.todayKey
                                            readonly property bool isSelected: key === root.selectedKey
                                            readonly property bool isSpan: inMonth && root.isDayHighlighted(modelData)
                                            readonly property int eventCount: inMonth ? root.agenda.eventsOn(key).length : 0
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 64

                                            Rectangle {
                                                anchors.centerIn: parent
                                                width: Math.min(parent.width, 60)
                                                height: 60
                                                radius: dayCell.isSelected || dayCell.isSpan ? 18 : 30
                                                color: dayCell.isSelected ? root.theme.primary
                                                    : dayCell.isSpan ? root.theme.primaryContainer
                                                    : dayMouse.containsMouse ? root.theme.surfaceContainerHighest
                                                    : root.theme.surfaceContainerHigh
                                                border.width: dayCell.isToday && !dayCell.isSelected && !dayCell.isSpan ? 2 : 0
                                                border.color: root.theme.primary
                                                Behavior on radius {
                                                    enabled: !root.singleDirection && !root.suppressCellBehavior
                                                    NumberAnimation { duration: 180; easing.type: Easing.OutBack }
                                                }
                                                Behavior on color {
                                                    enabled: !root.singleDirection && !root.suppressCellBehavior
                                                    ColorAnimation { duration: 120 }
                                                }
                                            }

                                            Column {
                                                anchors.centerIn: parent
                                                spacing: 4
                                                opacity: dayCell.inMonth ? 1 : 0.3

                                                Text {
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    text: dayCell.modelData.getDate()
                                                    font.family: root.theme.fontFamily
                                                    font.features: root.theme.textFont.features
                                                    font.pixelSize: 22
                                                    font.weight: dayCell.isSelected || dayCell.isToday ? Font.Bold : Font.DemiBold
                                                    color: dayCell.isSelected ? root.theme.primaryInk
                                                        : dayCell.isSpan ? root.theme.primaryContainerInk
                                                        : dayCell.isToday ? root.theme.primary
                                                        : dayCell.isWeekend ? root.theme.tertiary
                                                        : root.theme.overviewInk
                                                }

                                                Row {
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    height: 6
                                                    spacing: 4
                                                    Repeater {
                                                        model: dayCell.eventCount < 4 ? dayCell.eventCount : 0
                                                        Rectangle {
                                                            required property int index
                                                            width: 6; height: 6; radius: 3
                                                            color: dayCell.isSelected ? root.theme.primaryInk
                                                                : index % 2 === 0 ? root.theme.tertiary : root.theme.secondaryRole
                                                        }
                                                    }
                                                    Rectangle {
                                                        visible: dayCell.eventCount >= 4
                                                        width: 18; height: 5; radius: 3
                                                        color: dayCell.isSelected ? root.theme.primaryInk : root.theme.tertiary
                                                    }
                                                }
                                            }

                                            MouseArea {
                                                id: dayMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.selectDay(dayCell.modelData)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            ColumnLayout {
                id: sidebar
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredHeight: root.mainHeight
                Layout.maximumHeight: root.mainHeight
                Layout.alignment: Qt.AlignTop
                visible: root.showSidebar
                spacing: 12

                Rectangle {
                    id: heroCard
                    Layout.fillWidth: true
                    implicitHeight: heroRow.implicitHeight + 28
                    radius: 26
                    color: root.theme.tertiaryContainer

                    RowLayout {
                        id: heroRow
                        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 16; rightMargin: 16 }
                        spacing: 14

                        Rectangle {
                            Layout.preferredWidth: 70
                            Layout.preferredHeight: 70
                            radius: 21
                            color: root.theme.primary
                            Text {
                                anchors.centerIn: parent
                                text: root.agenda.selectedDate.getDate()
                                font.family: root.theme.fontFamily
                                font.features: root.theme.textFont.features
                                font.pixelSize: 32
                                font.weight: Font.Bold
                                color: root.theme.primaryInk
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 2
                            Text {
                                Layout.fillWidth: true
                                text: Qt.formatDateTime(root.agenda.selectedDate, "dddd")
                                elide: Text.ElideRight
                                font.family: root.theme.fontFamily
                                font.pixelSize: 26
                                font.weight: Font.Bold
                                color: root.theme.overviewInk
                            }
                            Text {
                                Layout.fillWidth: true
                                text: Qt.formatDateTime(root.agenda.selectedDate, "MMMM yyyy")
                                elide: Text.ElideRight
                                font.family: root.theme.fontFamily
                                font.pixelSize: 20
                                color: root.theme.overviewSecondary
                            }
                        }

                        Rectangle {
                            readonly property int count: root.agenda.eventsOn(root.selectedKey).length
                            visible: root.agenda.configured
                            implicitWidth: countText.implicitWidth + 24
                            implicitHeight: 38
                            radius: 19
                            color: count > 0 ? root.theme.primaryContainer : root.theme.surfaceContainerHighest
                            Text {
                                id: countText
                                anchors.centerIn: parent
                                text: parent.count === 0 ? "Free" : sidebar.width < 410 ? String(parent.count) : parent.count + (parent.count === 1 ? " event" : " events")
                                font.family: root.theme.fontFamily
                                font.features: root.theme.textFont.features
                                font.pixelSize: 19
                                font.weight: Font.DemiBold
                                color: parent.count > 0 ? root.theme.primaryContainerInk : root.theme.overviewSecondary
                            }
                        }
                    }
                }

                Flickable {
                    id: eventsFlick
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 0
                    Layout.preferredHeight: 0
                    visible: root.agenda.configured
                    clip: true
                    contentWidth: width
                    contentHeight: eventsCol.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                    PillWheel { flickable: eventsFlick }

                    ColumnLayout {
                        id: eventsCol
                        width: eventsFlick.width
                        spacing: 4
                        readonly property var selectedEvents: root.agenda.eventsOn(root.selectedKey)
                        readonly property var nextEvents: root.agenda.eventsOn(root.nextKey)

                        HoverHandler {
                            blocking: false
                            onHoveredChanged: { if (!hovered) root.hoveredEvent = null; }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            visible: eventsCol.selectedEvents.length === 0
                            implicitHeight: emptyLabel.implicitHeight + 28
                            radius: 22
                            color: root.theme.surfaceContainerHigh
                            Text {
                                id: emptyLabel
                                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 18; rightMargin: 18 }
                                text: root.emptyDayMessage(root.selectedKey)
                                font.family: root.theme.fontFamily
                                font.pixelSize: 19
                                color: root.theme.overviewSecondary
                                wrapMode: Text.Wrap
                            }
                        }

                        Repeater {
                            model: eventsCol.selectedEvents
                            onItemRemoved: (index, item) => { if (root.hoveredEvent === item) root.hoveredEvent = null; }
                            EventCard {
                                isFirst: index === 0
                                isLast: index === eventsCol.selectedEvents.length - 1
                                accentColor: root.eventAccent(index)
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            Layout.topMargin: 10
                            Layout.leftMargin: 6
                            Layout.bottomMargin: 2
                            text: root.nextDayLabel()
                            font.family: root.theme.fontFamily
                            font.pixelSize: 19
                            font.weight: Font.DemiBold
                            color: root.theme.overviewSecondary
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            visible: eventsCol.nextEvents.length === 0
                            implicitHeight: nextEmpty.implicitHeight + 26
                            radius: 20
                            color: root.theme.surfaceContainerHigh
                            Text {
                                id: nextEmpty
                                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 18; rightMargin: 18 }
                                text: root.emptyDayMessage(root.nextKey)
                                font.family: root.theme.fontFamily
                                font.pixelSize: 19
                                color: root.theme.overviewSecondary
                            }
                        }

                        Repeater {
                            model: eventsCol.nextEvents
                            onItemRemoved: (index, item) => { if (root.hoveredEvent === item) root.hoveredEvent = null; }
                            EventCard {
                                isFirst: index === 0
                                isLast: index === eventsCol.nextEvents.length - 1
                                accentColor: root.eventAccent(index + 2)
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            Layout.topMargin: 6
                            visible: root.showCalendarWarning
                            text: "Some calendars are unavailable"
                            font.family: root.theme.fontFamily
                            font.pixelSize: 17
                            color: root.theme.overviewSecondary
                            wrapMode: Text.Wrap
                        }
                    }
                }
            }
        }

        GridLayout {
            id: clocksBar
            Layout.fillWidth: true
            visible: root.showClocks
            readonly property int clockCount: root.agenda.clocks.length
            readonly property int rowCount: Math.max(1, Math.ceil(clockCount / columns))
            columns: Math.max(1, Math.min(clockCount, root.width >= 900 ? 4 : 2))
            columnSpacing: 4
            rowSpacing: 4
            uniformCellWidths: true

            Repeater {
                model: root.agenda.clocks
                Rectangle {
                    required property int index
                    required property var modelData
                    readonly property int row: Math.floor(index / clocksBar.columns)
                    readonly property int col: index % clocksBar.columns
                    readonly property bool isFirstRow: row === 0
                    readonly property bool isLastRow: row === clocksBar.rowCount - 1
                    readonly property bool isFirstCol: col === 0
                    readonly property bool isLastInRow: col === clocksBar.columns - 1 || index === clocksBar.clockCount - 1
                    Layout.fillWidth: true
                    implicitHeight: 56
                    topLeftRadius: isFirstRow && isFirstCol ? 22 : 6
                    topRightRadius: isFirstRow && isLastInRow ? 22 : 6
                    bottomLeftRadius: isLastRow && isFirstCol ? 22 : 6
                    bottomRightRadius: isLastRow && isLastInRow ? 22 : 6
                    color: root.theme.secondaryContainer

                    RowLayout {
                        anchors { fill: parent; leftMargin: 18; rightMargin: 18 }
                        spacing: 10
                        Text {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            elide: Text.ElideRight
                            text: {
                                const flag = root.countryFlag(modelData.country);
                                const name = modelData.name || "";
                                return flag ? flag + "  " + name : name;
                            }
                            font.family: root.theme.fontFamily
                            font.pixelSize: 20
                            font.weight: Font.Medium
                            color: root.theme.secondaryContainerInk
                        }
                        Text {
                            text: root.agenda.clockTime(modelData.offset)
                            font.family: root.theme.fontFamily
                            font.features: root.theme.textFont.features
                            font.pixelSize: 21
                            font.weight: Font.Bold
                            color: root.theme.primary
                        }
                    }
                }
            }
        }
    }

    component EventCard: Rectangle {
        id: evCard
        required property int index
        required property var modelData
        property bool isFirst: false
        property bool isLast: false
        property color accentColor: root.theme.primary
        readonly property bool hovered: evHover.hovered
        Layout.fillWidth: true
        implicitHeight: evRow.implicitHeight + 24
        topLeftRadius: hovered ? 18 : isFirst ? 22 : 6
        topRightRadius: topLeftRadius
        bottomLeftRadius: hovered ? 18 : isLast ? 22 : 6
        bottomRightRadius: bottomLeftRadius
        color: hovered ? root.theme.secondaryContainer : root.theme.surfaceContainerHigh
        Behavior on color { ColorAnimation { duration: 140 } }
        Behavior on topLeftRadius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
        Behavior on bottomLeftRadius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }

        HoverHandler {
            id: evHover
            blocking: false
            onHoveredChanged: {
                if (hovered) root.hoveredEvent = evCard;
                else if (root.hoveredEvent === evCard) root.hoveredEvent = null;
            }
        }

        RowLayout {
            id: evRow
            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 14; rightMargin: 14 }
            spacing: 12

            Rectangle {
                Layout.preferredWidth: 4
                Layout.fillHeight: true
                Layout.minimumHeight: 30
                radius: 2
                color: evCard.hovered ? root.theme.primary : evCard.accentColor
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 2
                Text {
                    Layout.fillWidth: true
                    text: evCard.modelData.title
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    font.family: root.theme.fontFamily
                    font.pixelSize: 21
                    font.weight: Font.DemiBold
                    color: evCard.hovered ? root.theme.secondaryContainerInk : root.theme.overviewInk
                }
                Text {
                    Layout.fillWidth: true
                    readonly property string timeText: root.eventTime(evCard.modelData)
                    visible: timeText.length > 0
                    text: timeText
                    font.family: root.theme.fontFamily
                    font.features: root.theme.textFont.features
                    font.pixelSize: 18
                    color: evCard.hovered ? Qt.alpha(root.theme.secondaryContainerInk, 0.8) : root.theme.overviewSecondary
                }
            }

            Rectangle {
                implicitWidth: chipText.implicitWidth + 20
                implicitHeight: 34
                radius: 17
                color: evCard.hovered ? root.theme.primaryContainer : root.theme.surfaceContainerHighest
                Text {
                    id: chipText
                    anchors.centerIn: parent
                    text: root.eventStartChip(evCard.modelData)
                    font.family: root.theme.fontFamily
                    font.features: root.theme.textFont.features
                    font.pixelSize: 18
                    font.weight: Font.Bold
                    color: evCard.hovered ? root.theme.primaryContainerInk : root.theme.primary
                }
            }
        }
    }

    component NavIcon: Rectangle {
        id: navIcon
        property string iconName: ""
        property string hintText: ""
        property int size: 42
        signal clicked()
        implicitWidth: size
        implicitHeight: size
        radius: iconMouse.containsMouse ? Math.round(size * 0.33) : size / 2
        color: iconMouse.containsMouse ? root.theme.primaryContainer : root.theme.surfaceContainerHighest
        Accessible.role: Accessible.Button
        Accessible.name: hintText
        Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
        Behavior on color { ColorAnimation { duration: 130 } }
        ShellIcon {
            anchors.centerIn: parent
            width: Math.round(navIcon.size * 0.52)
            height: width
            name: navIcon.iconName
            tint: iconMouse.containsMouse ? root.theme.primaryContainerInk : root.theme.overviewInk
        }
        MouseArea {
            id: iconMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: navIcon.clicked()
        }
    }
}
