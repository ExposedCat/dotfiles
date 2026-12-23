import QtQuick
import QtQuick.Controls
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
    property bool yearMode: shell.fixture && !!shell.fixtureData.calendarYearMode
    property date activeMonth: new Date(agenda.selectedDate.getFullYear(), agenda.selectedDate.getMonth(), 1)
    property Item hoveredEvent: null
    readonly property int desiredWidth: yearMode
        ? (showSidebar ? 1580 : 1160)
        : (showSidebar ? 1160 : 640)
    readonly property real leftWidth: showSidebar
        ? (yearMode
            ? Math.max(480, Math.min(Math.round((width - 16) * 0.70), width - 16 - 420))
            : Math.round((width - 16) * 0.55))
        : width
    readonly property real clocksAllowance: showClocks ? clocksBar.implicitHeight + 14 : 0
    readonly property real mainHeightBudget: Math.max(240, root.heightBudget - clocksAllowance)
    readonly property real mainHeight: Math.min(mainHeightBudget,
        root.yearMode ? yearLoader.implicitHeight : monthCard.implicitHeight)
    readonly property real panelHeight: mainHeight + clocksAllowance
    readonly property var hoveredSpan: {
        if (!hoveredEvent) return null;
        const event = hoveredEvent.modelData;
        const start = new Date(event.start).getTime();
        const end = new Date(event.end).getTime();
        return {start: start, end: Math.max(end, start + 1), uid: seriesUid(event), calendarId: event.calendarId};
    }

    implicitHeight: panelHeight
    contentWidth: width
    contentHeight: panelHeight
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar {}
    PillWheel { flickable: root }

    onSelectedKeyChanged: {
        hoveredEvent = null;
        eventsFlick.contentY = 0;
    }
    onEnabledChanged: {
        if (!enabled) hoveredEvent = null;
    }

    function ensureYearLoaded(year) {
        if (agenda.rangeStart.getFullYear() !== year || agenda.rangeStart.getMonth() !== 0)
            agenda.rangeStart = new Date(year, 0, 1);
    }

    function stepMonth(delta) {
        hoveredEvent = null;
        const next = agenda.monthOffset(activeMonth, delta);
        activeMonth = next;
        ensureYearLoaded(next.getFullYear());
    }

    function stepYear(delta) {
        hoveredEvent = null;
        const nextYear = agenda.rangeStart.getFullYear() + delta;
        ensureYearLoaded(nextYear);
        activeMonth = new Date(nextYear, activeMonth.getMonth(), 1);
    }

    function goToday() {
        hoveredEvent = null;
        const now = shell.clock.date;
        ensureYearLoaded(now.getFullYear());
        activeMonth = new Date(now.getFullYear(), now.getMonth(), 1);
        agenda.selectDate(now);
    }

    function selectDay(date) {
        ensureYearLoaded(date.getFullYear());
        activeMonth = new Date(date.getFullYear(), date.getMonth(), 1);
        agenda.selectDate(date);
    }

    function openMonth(year, month) {
        hoveredEvent = null;
        ensureYearLoaded(year);
        activeMonth = new Date(year, month, 1);
        yearMode = false;
    }

    function toggleYearMode() {
        hoveredEvent = null;
        if (!yearMode) ensureYearLoaded(activeMonth.getFullYear());
        yearMode = !yearMode;
    }

    function monthDays(first, compact) {
        const start = (first.getDay() + 6) % 7;
        const daysInMonth = new Date(first.getFullYear(), first.getMonth() + 1, 0).getDate();
        const count = compact ? 42 : (start + daysInMonth <= 35 ? 35 : 42);
        return Array.from({length: count}, (_, i) => new Date(first.getFullYear(), first.getMonth(), 1 - start + i));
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

            // ============ LEFT: 1M BENTO MONTH OR 12M YEAR BENTO ============
            Item {
                id: leftColumn
                Layout.preferredWidth: root.leftWidth
                Layout.minimumWidth: root.leftWidth
                Layout.maximumWidth: root.leftWidth
                Layout.preferredHeight: root.mainHeight
                Layout.maximumHeight: root.mainHeight
                Layout.alignment: Qt.AlignTop
                implicitHeight: root.yearMode ? yearLoader.implicitHeight : monthCard.implicitHeight

                // --- 1. BENTO MONTH (DEFAULT) ---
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
                                    id: yearHeadingPill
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

                            NavPill {
                                label: "Today"
                                onClicked: root.goToday()
                            }

                            NavPill {
                                label: "Year"
                                accent: true
                                onClicked: root.toggleYearMode()
                            }

                            NavIcon {
                                iconName: "chevron-left"
                                hintText: "Previous month"
                                onClicked: root.stepMonth(-1)
                            }

                            NavIcon {
                                iconName: "chevron-right"
                                hintText: "Next month"
                                onClicked: root.stepMonth(1)
                            }
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            columns: 7
                            columnSpacing: 4
                            rowSpacing: 6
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

                            Repeater {
                                model: root.monthDays(root.activeMonth)
                                Item {
                                    id: dayCell
                                    required property int index
                                    required property date modelData
                                    readonly property string key: root.agenda.dayKey(modelData)
                                    readonly property bool inMonth: modelData.getMonth() === root.activeMonth.getMonth()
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
                                        Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
                                        Behavior on color { ColorAnimation { duration: 120 } }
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

                // --- 3. YEAR BENTO (12 MONTHS, ON-DEMAND) ---
                Loader {
                    id: yearLoader
                    width: parent.width
                    active: root.yearMode
                    visible: root.yearMode
                    sourceComponent: yearComponent
                }
            }

            // ============ RIGHT: DATE HERO + FULL-HEIGHT SCROLLABLE AGENDA ============
            ColumnLayout {
                id: sidebar
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredHeight: root.mainHeight
                Layout.maximumHeight: root.mainHeight
                Layout.alignment: Qt.AlignTop
                visible: root.showSidebar
                spacing: 12

                // Date Hero Card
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

                // Scrollable Segmented Events List (bounded strictly to calendar height)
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

                        // Empty message for selected day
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

                        // Selected day segmented events
                        Repeater {
                            model: eventsCol.selectedEvents
                            onItemRemoved: (index, item) => { if (root.hoveredEvent === item) root.hoveredEvent = null; }
                            EventCard {
                                isFirst: index === 0
                                isLast: index === eventsCol.selectedEvents.length - 1
                                accentColor: root.eventAccent(index)
                            }
                        }

                        // Next day section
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

        // ============ BOTTOM: FULL-WIDTH SEGMENTED WORLD CLOCKS STRIP ============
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

    // ============ 12-MONTH YEAR BENTO COMPONENT ============
    Component {
        id: yearComponent

        ColumnLayout {
            id: yearRoot
            readonly property int year: root.agenda.rangeStart.getFullYear()
            readonly property int todayYear: root.shell.clock.date.getFullYear()
            readonly property int todayMonth: root.shell.clock.date.getMonth()
            readonly property real rowBudget: Math.min(320, Math.max(150, Math.floor((root.mainHeightBudget - 52 - 24) / 3)))
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                NavIcon {
                    iconName: "chevron-left"
                    hintText: "Previous year"
                    onClicked: root.stepYear(-1)
                }

                Text {
                    text: String(yearRoot.year)
                    font.family: root.theme.fontFamily
                    font.features: root.theme.textFont.features
                    font.pixelSize: 30
                    font.weight: Font.Bold
                    color: root.theme.primary
                }

                NavIcon {
                    iconName: "chevron-right"
                    hintText: "Next year"
                    onClicked: root.stepYear(1)
                }

                Item { Layout.fillWidth: true }

                NavPill {
                    label: "Today"
                    onClicked: root.goToday()
                }

                NavPill {
                    label: "Month"
                    accent: true
                    onClicked: root.toggleYearMode()
                }
            }

            GridLayout {
                Layout.fillWidth: true
                columns: 4
                columnSpacing: 10
                rowSpacing: 10

                Repeater {
                    model: 12
                    Rectangle {
                        id: miniCard
                        required property int index
                        readonly property date first: new Date(yearRoot.year, index, 1)
                        readonly property bool isCurrentMonth: yearRoot.year === yearRoot.todayYear && index === yearRoot.todayMonth
                        readonly property bool isPastMonth: yearRoot.year < yearRoot.todayYear || (yearRoot.year === yearRoot.todayYear && index < yearRoot.todayMonth)
                        readonly property int cellH: Math.max(18, Math.min(36, Math.floor((yearRoot.rowBudget - 96) / 6)))
                        readonly property int cellFont: Math.max(13, Math.min(19, Math.round(cellH * 0.52)))
                        readonly property int dotSize: Math.max(3, Math.min(5, Math.floor(cellH / 8)))
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        implicitHeight: miniCol.implicitHeight + 20
                        radius: 22
                        color: isCurrentMonth ? root.theme.primaryContainer : root.theme.surfaceContainerHigh
                        opacity: isPastMonth ? 0.72 : 1

                        ColumnLayout {
                            id: miniCol
                            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
                            spacing: 4

                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 28
                                radius: 10
                                color: miniTitleMouse.containsMouse ? Qt.alpha(root.theme.overviewInk, 0.1) : "transparent"

                                RowLayout {
                                    anchors { fill: parent; leftMargin: 4; rightMargin: 4 }
                                    Text {
                                        text: Qt.formatDateTime(miniCard.first, "MMMM")
                                        font.family: root.theme.fontFamily
                                        font.pixelSize: Math.max(17, Math.min(21, miniCard.cellFont + 2))
                                        font.weight: Font.Bold
                                        color: miniCard.isCurrentMonth ? root.theme.primary : root.theme.overviewInk
                                    }
                                    Item { Layout.fillWidth: true }
                                    Text {
                                        visible: miniTitleMouse.containsMouse
                                        text: "↗"
                                        font.family: root.theme.fontFamily
                                        font.pixelSize: 16
                                        color: root.theme.primary
                                    }
                                }

                                MouseArea {
                                    id: miniTitleMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.openMonth(yearRoot.year, miniCard.index)
                                }
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: 7
                                columnSpacing: 2
                                rowSpacing: 2
                                uniformCellWidths: true

                                Repeater {
                                    model: ["M", "T", "W", "T", "F", "S", "S"]
                                    Text {
                                        required property int index
                                        required property string modelData
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: Math.max(14, Math.round(miniCard.cellH * 0.65))
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                        text: modelData
                                        font.family: root.theme.fontFamily
                                        font.pixelSize: Math.max(11, miniCard.cellFont - 1)
                                        font.weight: Font.DemiBold
                                        color: index >= 5 ? root.theme.tertiary : Qt.alpha(root.theme.overviewSecondary, 0.72)
                                    }
                                }

                                Repeater {
                                    model: root.monthDays(miniCard.first, true)
                                    Item {
                                        id: yDay
                                        required property date modelData
                                        readonly property string key: root.agenda.dayKey(modelData)
                                        readonly property bool inMonth: modelData.getMonth() === miniCard.index
                                        readonly property bool isToday: inMonth && key === root.todayKey
                                        readonly property bool isSelected: inMonth && key === root.selectedKey
                                        readonly property bool isSpan: inMonth && root.isDayHighlighted(modelData)
                                        readonly property int eventCount: inMonth ? root.agenda.eventsOn(key).length : 0
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: miniCard.cellH
                                        opacity: inMonth ? 1 : 0
                                        enabled: inMonth

                                        Rectangle {
                                            anchors.centerIn: parent
                                            width: Math.min(parent.width, miniCard.cellH)
                                            height: width
                                            radius: yDay.isSelected || yDay.isSpan ? Math.round(width * 0.3) : width / 2
                                            color: yDay.isSelected ? root.theme.primary
                                                : yDay.isSpan ? root.theme.secondaryRole
                                                : yDayMouse.containsMouse ? Qt.alpha(root.theme.overviewInk, 0.14)
                                                : "transparent"
                                            border.width: yDay.isToday && !yDay.isSelected ? 1.5 : 0
                                            border.color: root.theme.primary
                                        }

                                        Column {
                                            anchors.centerIn: parent
                                            spacing: 1

                                            Text {
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                text: yDay.modelData.getDate()
                                                font.family: root.theme.fontFamily
                                                font.features: root.theme.textFont.features
                                                font.pixelSize: miniCard.cellFont
                                                font.weight: yDay.isSelected || yDay.isToday || yDay.eventCount > 0 ? Font.Bold : Font.Normal
                                                color: yDay.isSelected ? root.theme.primaryInk
                                                    : yDay.isSpan ? root.theme.secondaryInk
                                                    : yDay.isToday ? root.theme.primary
                                                    : miniCard.isCurrentMonth ? root.theme.primaryContainerInk
                                                    : root.theme.overviewInk
                                            }

                                            Row {
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                height: miniCard.dotSize
                                                spacing: 2
                                                Repeater {
                                                    model: yDay.eventCount < 4 ? yDay.eventCount : 0
                                                    Rectangle {
                                                        required property int index
                                                        width: miniCard.dotSize
                                                        height: miniCard.dotSize
                                                        radius: width / 2
                                                        color: yDay.isSelected ? root.theme.primaryInk
                                                            : yDay.isSpan ? root.theme.secondaryInk
                                                            : index % 2 === 0 ? root.theme.tertiary : root.theme.secondaryRole
                                                    }
                                                }
                                                Rectangle {
                                                    visible: yDay.eventCount >= 4
                                                    width: miniCard.dotSize * 3
                                                    height: miniCard.dotSize
                                                    radius: height / 2
                                                    color: yDay.isSelected ? root.theme.primaryInk : root.theme.tertiary
                                                }
                                            }
                                        }

                                        MouseArea {
                                            id: yDayMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.selectDay(yDay.modelData)
                                        }
                                    }
                                }
                            }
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

    component NavPill: Rectangle {
        id: navPill
        property string label: ""
        property bool accent: false
        signal clicked()
        implicitWidth: pillLbl.implicitWidth + 28
        implicitHeight: 42
        radius: navMouse.containsMouse ? 14 : 21
        color: accent
            ? (navMouse.containsMouse ? root.theme.primary : root.theme.primaryContainer)
            : (navMouse.containsMouse ? root.theme.primaryContainer : root.theme.surfaceContainerHighest)
        Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
        Behavior on color { ColorAnimation { duration: 130 } }
        Text {
            id: pillLbl
            anchors.centerIn: parent
            text: navPill.label
            font.family: root.theme.fontFamily
            font.pixelSize: 19
            font.weight: Font.DemiBold
            color: navPill.accent && navMouse.containsMouse ? root.theme.primaryInk
                : navPill.accent || navMouse.containsMouse ? root.theme.primaryContainerInk
                : root.theme.overviewInk
        }
        MouseArea {
            id: navMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: navPill.clicked()
        }
    }

    component NavIcon: Rectangle {
        id: navIcon
        property string iconName: ""
        property string hintText: ""
        signal clicked()
        implicitWidth: 42
        implicitHeight: 42
        radius: iconMouse.containsMouse ? 14 : 21
        color: iconMouse.containsMouse ? root.theme.primaryContainer : root.theme.surfaceContainerHighest
        Accessible.role: Accessible.Button
        Accessible.name: hintText
        Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
        Behavior on color { ColorAnimation { duration: 130 } }
        ShellIcon {
            anchors.centerIn: parent
            width: 22; height: 22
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
