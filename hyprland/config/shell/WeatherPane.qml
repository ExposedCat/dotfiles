import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Flickable {
    id: root
    required property var shell
    required property var theme
    readonly property var weather: shell.weather
    readonly property bool pickingLocation: !weather.location || changingLocation
    readonly property bool hasSearched: !!weather.searchedQuery && query === weather.searchedQuery
    readonly property string query: search.text.trim()
    property bool changingLocation: false
    readonly property var daily: weather.forecast?.daily
    readonly property var visibleDays: (daily?.time || []).slice(0, 6)
    readonly property real todayLow: daily?.temperature_2m_min?.[0] ?? NaN
    readonly property real todayHigh: daily?.temperature_2m_max?.[0] ?? NaN
    readonly property real todayPrecip: daily?.precipitation_probability_max?.[0] ?? NaN
    readonly property var weeklyRange: {
        const count = visibleDays.length;
        const lows = (daily?.temperature_2m_min || []).slice(0, count).filter(Number.isFinite);
        const highs = (daily?.temperature_2m_max || []).slice(0, count).filter(Number.isFinite);
        return lows.length && highs.length ? {
            min: Math.min(...lows),
            span: Math.max(1, Math.max(...highs) - Math.min(...lows))
        } : {min: 0, span: 1};
    }
    implicitHeight: content.implicitHeight
    contentHeight: content.implicitHeight
    contentWidth: width
    boundsBehavior: Flickable.StopAtBounds
    clip: true
    PillWheel { flickable: root }

    function focusSearch() {
        if (pickingLocation) search.forceActiveFocus();
    }

    function activate() {
        changingLocation = false;
        search.clear();
        contentY = 0;
        weather.refresh();
    }

    function choose(place) {
        weather.selectPlace(place);
        closeLocationPicker();
    }

    function closeLocationPicker() {
        changingLocation = false;
        search.clear();
        contentY = 0;
        locationButton.forceActiveFocus();
    }

    ColumnLayout {
        id: content
        width: root.width
        spacing: 12

        ColumnLayout {
            Layout.fillWidth: true
            visible: root.pickingLocation
            spacing: 10

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 54
                radius: 27
                color: root.theme.surfaceContainerHighest

                RowLayout {
                    anchors { fill: parent; leftMargin: 18; rightMargin: 8 }
                    spacing: 12
                    ShellIcon {
                        name: "search"
                        Layout.preferredWidth: 22; Layout.preferredHeight: 22
                        tint: root.theme.primary
                    }
                    TextField {
                        id: search
                        objectName: "weatherLocationSearch"
                        Layout.fillWidth: true
                        implicitHeight: 46
                        font: root.theme.textFont
                        color: root.theme.text
                        placeholderText: "City or postal code"
                        placeholderTextColor: root.theme.secondary
                        Accessible.name: placeholderText
                        maximumLength: 120
                        selectByMouse: true
                        background: null
                        onAccepted: root.weather.findPlaces(root.query)
                    }
                    ShellButton {
                        theme: root.theme
                        text: "Search"
                        radius: 19
                        implicitHeight: 38
                        color: enabled ? root.theme.primary : root.theme.surfaceContainerHigh
                        textTint: enabled ? root.theme.primaryInk : root.theme.secondary
                        enabled: root.query.length >= 2 && !root.weather.searching
                        onClicked: root.weather.findPlaces(root.query)
                    }
                    ShellButton {
                        objectName: "weatherLocationCancel"
                        visible: !!root.weather.location
                        theme: root.theme
                        text: "Cancel"
                        radius: 19
                        implicitHeight: 38
                        color: root.theme.surfaceContainerHigh
                        onClicked: root.closeLocationPicker()
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                visible: text.length > 0
                text: !root.hasSearched ? ""
                    : root.weather.searching ? "Searching…"
                    : root.weather.searchFailed ? "Location search failed. Try again."
                    : root.weather.places.length === 0 ? "No matching locations" : ""
                color: root.theme.secondary
                font: root.theme.textFont
                wrapMode: Text.Wrap
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: placeList.count > 0
                spacing: 4

                Repeater {
                    id: placeList
                    model: root.pickingLocation && root.hasSearched && !root.weather.searching ? root.weather.places : []
                    Rectangle {
                        id: placeRow
                        required property int index
                        required property var modelData
                        readonly property bool hovered: placeMouse.containsMouse
                        Layout.fillWidth: true
                        implicitHeight: 66
                        topLeftRadius: hovered ? 18 : index === 0 ? 22 : 6
                        topRightRadius: topLeftRadius
                        bottomLeftRadius: hovered ? 18 : index === placeList.count - 1 ? 22 : 6
                        bottomRightRadius: bottomLeftRadius
                        color: hovered ? root.theme.primaryContainer : root.theme.surfaceContainerHigh
                        Behavior on color { ColorAnimation { duration: 140 } }
                        Behavior on topLeftRadius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
                        Behavior on bottomLeftRadius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }

                        ColumnLayout {
                            anchors { left: parent.left; right: parent.right; margins: 18; verticalCenter: parent.verticalCenter }
                            spacing: 2
                            Text {
                                Layout.fillWidth: true
                                text: placeRow.modelData.name
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.family: root.theme.fontFamily
                                font.pixelSize: 20
                                font.weight: Font.DemiBold
                                color: placeRow.hovered ? root.theme.primaryContainerInk : root.theme.overviewInk
                            }
                            Text {
                                Layout.fillWidth: true
                                visible: text.length > 0
                                text: root.weather.region(placeRow.modelData, true)
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.family: root.theme.fontFamily
                                font.pixelSize: 18
                                color: placeRow.hovered ? Qt.alpha(root.theme.primaryContainerInk, 0.8) : root.theme.overviewSecondary
                            }
                        }

                        MouseArea {
                            id: placeMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.choose(placeRow.modelData)
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: !root.pickingLocation
            spacing: 12

            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 46
                Layout.minimumWidth: 0
                Layout.fillHeight: true
                spacing: 12

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    implicitHeight: heroColumn.implicitHeight + 36
                    radius: root.theme.overviewTileRadius
                    color: root.theme.tertiaryContainer

                    ColumnLayout {
                        id: heroColumn
                        anchors { fill: parent; margins: 18 }
                        spacing: 16

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Button {
                                id: locationButton
                                objectName: "weatherLocationButton"
                                Layout.maximumWidth: Math.max(140, heroColumn.width - (hlPill.visible ? hlPill.implicitWidth + 10 : 0))
                                implicitHeight: 44
                                leftPadding: 16
                                rightPadding: 14
                                topPadding: 0
                                bottomPadding: 0
                                hoverEnabled: true
                                text: {
                                    const place = root.weather.location;
                                    const region = place?.country || place?.admin1;
                                    return region && region !== place.name ? place.name + ", " + region : place?.name ?? "";
                                }
                                Accessible.name: "Change weather location, " + text
                                background: Rectangle {
                                    radius: locationButton.hovered || locationButton.visualFocus ? 16 : 22
                                    color: locationButton.hovered || locationButton.visualFocus
                                        ? root.theme.primaryContainer
                                        : root.theme.surfaceContainerHighest
                                    Behavior on radius { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }
                                    Behavior on color { ColorAnimation { duration: 140 } }
                                }
                                contentItem: RowLayout {
                                    spacing: 8
                                    Text {
                                        Layout.fillWidth: true; Layout.minimumWidth: 0
                                        text: locationButton.text
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        font.family: root.theme.fontFamily
                                        font.pixelSize: 20
                                        font.weight: Font.DemiBold
                                        color: locationButton.hovered ? root.theme.primaryContainerInk : root.theme.overviewInk
                                    }
                                    ShellIcon {
                                        name: "chevron-down"
                                        Layout.preferredWidth: 18; Layout.preferredHeight: 18
                                        tint: root.theme.primary
                                    }
                                }
                                HoverHandler { cursorShape: Qt.PointingHandCursor }
                                onClicked: {
                                    root.changingLocation = true;
                                    root.contentY = 0;
                                    root.focusSearch();
                                }
                            }

                            Item { Layout.fillWidth: true }

                            Row {
                                visible: root.weather.loading
                                spacing: 8
                                Spinner {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 18; height: 18
                                    running: visible
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Updating"
                                    font.family: root.theme.fontFamily
                                    font.pixelSize: 17
                                    font.weight: Font.Medium
                                    color: root.theme.primary
                                }
                            }

                            Rectangle {
                                id: hlPill
                                visible: !root.weather.loading && Number.isFinite(root.todayHigh) && Number.isFinite(root.todayLow)
                                implicitWidth: hlRow.implicitWidth + 24
                                implicitHeight: 42
                                radius: 21
                                color: Qt.alpha(root.theme.overviewInk, 0.07)

                                Row {
                                    id: hlRow
                                    anchors.centerIn: parent
                                    spacing: 6
                                    Text {
                                        text: "H"
                                        font.family: root.theme.fontFamily; font.pixelSize: 18; font.weight: Font.Medium
                                        color: root.theme.overviewSecondary
                                    }
                                    Text {
                                        text: root.weather.rounded(root.todayHigh, "°")
                                        font.family: root.theme.fontFamily; font.features: root.theme.textFont.features
                                        font.pixelSize: 18; font.weight: Font.Bold
                                        color: root.theme.primary
                                    }
                                    Text {
                                        text: "·  L"
                                        font.family: root.theme.fontFamily; font.pixelSize: 18; font.weight: Font.Medium
                                        color: root.theme.overviewSecondary
                                    }
                                    Text {
                                        text: root.weather.rounded(root.todayLow, "°")
                                        font.family: root.theme.fontFamily; font.features: root.theme.textFont.features
                                        font.pixelSize: 18; font.weight: Font.Bold
                                        color: root.theme.primary
                                    }
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            visible: !!root.weather.current
                            spacing: 14

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 2

                                Text {
                                    text: root.weather.rounded(root.weather.current?.temperature_2m, "°")
                                    textFormat: Text.PlainText
                                    font.family: root.theme.fontFamily
                                    font.features: root.theme.textFont.features
                                    font.pixelSize: 76
                                    font.weight: Font.DemiBold
                                    font.letterSpacing: -2
                                    lineHeight: 0.92
                                    color: root.theme.overviewInk
                                }
                                Text {
                                    Layout.fillWidth: true
                                    Layout.topMargin: 4
                                    text: root.weather.day.label
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    font.family: root.theme.fontFamily
                                    font.pixelSize: 22
                                    font.weight: Font.DemiBold
                                    color: root.theme.primary
                                }
                                Text {
                                    Layout.fillWidth: true
                                    visible: Number.isFinite(root.todayPrecip)
                                    text: root.weather.rounded(root.todayPrecip, "%") + " precip today"
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    font.family: root.theme.fontFamily
                                    font.features: root.theme.textFont.features
                                    font.pixelSize: 18
                                    color: root.theme.overviewSecondary
                                }
                            }

                            Item {
                                readonly property var badge: root.theme.weatherBadgeStyle(root.weather.day.symbol)
                                Layout.preferredWidth: 96
                                Layout.preferredHeight: 96
                                Layout.alignment: Qt.AlignVCenter
                                ExpressiveShape {
                                    anchors.fill: parent
                                    variant: parent.badge.shape
                                    color: parent.badge.fill
                                }
                                ShellIcon {
                                    anchors.centerIn: parent
                                    anchors.verticalCenterOffset: Math.round(parent.height * parent.badge.offsetY)
                                    width: 44; height: 44
                                    name: root.weather.day.symbol
                                    tint: parent.badge.ink
                                }
                            }
                        }

                        // Hero Shimmer Skeleton when loading without cached weather
                        RowLayout {
                            Layout.fillWidth: true
                            visible: !root.weather.current && root.weather.loading
                            spacing: 14

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 10
                                SkeletonBar { theme: root.theme; active: !root.weather.current && root.weather.loading; Layout.preferredWidth: 112; Layout.preferredHeight: 58; radius: 18 }
                                SkeletonBar { theme: root.theme; active: !root.weather.current && root.weather.loading; Layout.preferredWidth: 164; Layout.preferredHeight: 20 }
                                SkeletonBar { theme: root.theme; active: !root.weather.current && root.weather.loading; Layout.preferredWidth: 132; Layout.preferredHeight: 16 }
                            }

                            Item {
                                Layout.preferredWidth: 96
                                Layout.preferredHeight: 96
                                Layout.alignment: Qt.AlignVCenter
                                ExpressiveShape {
                                    anchors.fill: parent
                                    variant: "sunny12"
                                    color: root.theme.weatherBadge
                                    opacity: 0.45
                                    RotationAnimator on rotation {
                                        from: 0; to: 360; duration: 14000; loops: Animation.Infinite
                                        running: root.visible && !root.weather.current && root.weather.loading
                                    }
                                }
                            }
                        }
                    }
                }

                // Metric Skeletons while loading
                RowLayout {
                    Layout.fillWidth: true
                    visible: !root.weather.current && root.weather.loading
                    spacing: 10
                    Repeater {
                        model: 3
                        Rectangle {
                            id: skelTile
                            required property int index
                            Layout.fillWidth: true; Layout.preferredWidth: 1
                            implicitHeight: 104
                            radius: index === 1 ? height / 2 : 24
                            color: index === 0 ? root.theme.surfaceContainerHigh
                                : index === 1 ? root.theme.secondaryContainer
                                : root.theme.primaryContainer
                            Column {
                                anchors { left: parent.left; right: parent.right; margins: 18; verticalCenter: parent.verticalCenter }
                                spacing: 10
                                SkeletonBar {
                                    theme: root.theme; active: !root.weather.current && root.weather.loading
                                    anchors.horizontalCenter: skelTile.index === 1 ? parent.horizontalCenter : undefined
                                    width: 68; height: 14
                                }
                                SkeletonBar {
                                    theme: root.theme; active: !root.weather.current && root.weather.loading
                                    anchors.horizontalCenter: skelTile.index === 1 ? parent.horizontalCenter : undefined
                                    width: 54; height: 26
                                }
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    visible: !!root.weather.current
                    spacing: 10

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        implicitHeight: 104
                        radius: 24
                        color: root.theme.surfaceContainerHigh

                        Column {
                            anchors { left: parent.left; right: parent.right; margins: 16; verticalCenter: parent.verticalCenter }
                            spacing: 4
                            Text {
                                text: "Feels like"
                                font.family: root.theme.fontFamily; font.pixelSize: 18; font.weight: Font.Medium
                                color: root.theme.overviewSecondary
                            }
                            Text {
                                text: root.weather.rounded(root.weather.current?.apparent_temperature, "°")
                                font.family: root.theme.fontFamily; font.features: root.theme.textFont.features
                                font.pixelSize: 32; font.weight: Font.DemiBold
                                color: root.theme.overviewInk
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        implicitHeight: 104
                        radius: height / 2
                        color: root.theme.secondaryContainer

                        Column {
                            anchors.centerIn: parent
                            spacing: 4
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "Humidity"
                                font.family: root.theme.fontFamily; font.pixelSize: 18; font.weight: Font.Medium
                                color: Qt.alpha(root.theme.secondaryContainerInk, 0.78)
                            }
                            Row {
                                anchors.horizontalCenter: parent.horizontalCenter
                                spacing: 2
                                Text {
                                    id: humidVal
                                    text: root.weather.rounded(root.weather.current?.relative_humidity_2m, "")
                                    font.family: root.theme.fontFamily; font.features: root.theme.textFont.features
                                    font.pixelSize: 32; font.weight: Font.DemiBold
                                    color: root.theme.secondaryContainerInk
                                }
                                Text {
                                    anchors.baseline: humidVal.baseline
                                    text: "%"
                                    font.family: root.theme.fontFamily; font.pixelSize: 18; font.weight: Font.Medium
                                    color: Qt.alpha(root.theme.secondaryContainerInk, 0.78)
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        implicitHeight: 104
                        radius: 24
                        color: root.theme.primaryContainer

                        Column {
                            anchors { left: parent.left; right: parent.right; margins: 16; verticalCenter: parent.verticalCenter }
                            spacing: 4
                            Text {
                                text: "Wind"
                                font.family: root.theme.fontFamily; font.pixelSize: 18; font.weight: Font.Medium
                                color: Qt.alpha(root.theme.primaryContainerInk, 0.78)
                            }
                            Row {
                                spacing: 4
                                Text {
                                    id: windVal
                                    text: root.weather.rounded(root.weather.current?.wind_speed_10m, "")
                                    font.family: root.theme.fontFamily; font.features: root.theme.textFont.features
                                    font.pixelSize: 31; font.weight: Font.DemiBold
                                    color: root.theme.primaryContainerInk
                                }
                                Text {
                                    anchors.baseline: windVal.baseline
                                    text: "km/h"
                                    font.family: root.theme.fontFamily; font.pixelSize: 17; font.weight: Font.Medium
                                    color: Qt.alpha(root.theme.primaryContainerInk, 0.78)
                                }
                            }
                        }
                    }
                }
            }

            ColumnLayout {
                id: forecastRows
                Layout.fillWidth: true
                Layout.preferredWidth: 54
                Layout.minimumWidth: 0
                Layout.fillHeight: true
                visible: !!root.weather.current && forecast.count > 0
                spacing: 4
                readonly property int dateWidth: Math.ceil(Math.max(0, ...children.map(row => row.dateTextWidth ?? 0)))
                readonly property int rainWidth: Math.ceil(Math.max(0, ...children.map(row => row.rainTextWidth ?? 0)))
                readonly property int temperatureWidth: Math.ceil(Math.max(0, ...children.map(row => row.temperatureTextWidth ?? 0)))

                Repeater {
                    id: forecast
                    model: root.visibleDays
                    Rectangle {
                        id: day
                        required property int index
                        required property string modelData
                        readonly property var condition: root.weather.condition(root.daily?.weather_code?.[index], true)
                        readonly property real low: root.daily?.temperature_2m_min?.[index] ?? NaN
                        readonly property real high: root.daily?.temperature_2m_max?.[index] ?? NaN
                        readonly property real precip: root.daily?.precipitation_probability_max?.[index] ?? NaN
                        readonly property real dateTextWidth: dateLabel.implicitWidth
                        readonly property real rainTextWidth: rainLabel.implicitWidth
                        readonly property real temperatureTextWidth: Math.max(lowLabel.implicitWidth, highLabel.implicitWidth)
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        implicitHeight: 58
                        topLeftRadius: index === 0 ? 24 : 6
                        topRightRadius: topLeftRadius
                        bottomLeftRadius: index === forecast.count - 1 ? 24 : 6
                        bottomRightRadius: bottomLeftRadius
                        color: index === 0 ? "#393438" : root.theme.surfaceContainerHigh

                        RowLayout {
                            anchors { fill: parent; leftMargin: 18; rightMargin: 18 }
                            spacing: 14

                            Text {
                                id: dateLabel
                                Layout.preferredWidth: forecastRows.dateWidth
                                text: day.index === 0 ? "Today" : Qt.formatDateTime(new Date(day.modelData + "T12:00:00"), "ddd d")
                                font.family: root.theme.fontFamily
                                font.features: root.theme.textFont.features
                                font.pixelSize: 20
                                font.weight: Font.DemiBold
                                color: root.theme.overviewInk
                            }

                            ShellIcon {
                                Layout.preferredWidth: 26; Layout.preferredHeight: 26
                                name: day.condition.symbol
                                tint: root.theme.weatherIconColor(day.condition.icon)
                            }

                            Text {
                                id: rainLabel
                                Layout.preferredWidth: forecastRows.rainWidth
                                text: root.weather.rounded(day.precip, "%")
                                Accessible.name: "Chance of precipitation " + text
                                horizontalAlignment: Text.AlignRight
                                font.family: root.theme.fontFamily
                                font.features: root.theme.textFont.features
                                font.pixelSize: 18
                                font.weight: Font.DemiBold
                                color: day.precip >= 20 ? root.theme.secondaryRole : Qt.alpha(root.theme.overviewSecondary, 0.38)
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 12

                                Text {
                                    id: lowLabel
                                    Layout.preferredWidth: forecastRows.temperatureWidth
                                    text: root.weather.rounded(day.low, "°")
                                    horizontalAlignment: Text.AlignRight
                                    font.family: root.theme.fontFamily
                                    font.features: root.theme.textFont.features
                                    font.pixelSize: 20
                                    font.weight: Font.Medium
                                    color: root.theme.overviewSecondary
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 36
                                    Layout.preferredHeight: 9
                                    radius: 5
                                    color: root.theme.surfaceContainerHighest
                                    clip: true

                                    Rectangle {
                                        visible: Number.isFinite(day.low) && Number.isFinite(day.high)
                                        x: visible ? parent.width * (day.low - root.weeklyRange.min) / root.weeklyRange.span : 0
                                        width: visible ? Math.min(parent.width - x, Math.max(9, parent.width * (day.high - day.low) / root.weeklyRange.span)) : 0
                                        height: parent.height
                                        radius: 5
                                        gradient: Gradient {
                                            orientation: Gradient.Horizontal
                                            GradientStop { position: 0.0; color: root.theme.secondaryRole }
                                            GradientStop { position: 0.5; color: root.theme.primary }
                                            GradientStop { position: 1.0; color: root.theme.tertiary }
                                        }
                                    }
                                }

                                Text {
                                    id: highLabel
                                    Layout.preferredWidth: forecastRows.temperatureWidth
                                    text: root.weather.rounded(day.high, "°")
                                    horizontalAlignment: Text.AlignLeft
                                    font.family: root.theme.fontFamily
                                    font.features: root.theme.textFont.features
                                    font.pixelSize: 20
                                    font.weight: Font.Bold
                                    color: root.theme.overviewInk
                                }
                            }
                        }
                    }
                }
            }

            // Daily Skeleton Rows while loading
            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 54
                Layout.minimumWidth: 0
                Layout.fillHeight: true
                visible: !root.weather.current && root.weather.loading
                spacing: 4
                Repeater {
                    model: 6
                    Rectangle {
                        required property int index
                        Layout.fillWidth: true; Layout.fillHeight: true
                        implicitHeight: 58
                        topLeftRadius: index === 0 ? 24 : 6; topRightRadius: topLeftRadius
                        bottomLeftRadius: index === 5 ? 24 : 6; bottomRightRadius: bottomLeftRadius
                        color: root.theme.surfaceContainerHigh
                        RowLayout {
                            anchors { fill: parent; leftMargin: 18; rightMargin: 18 }
                            spacing: 14
                            SkeletonBar { theme: root.theme; active: !root.weather.current && root.weather.loading; Layout.preferredWidth: 68; Layout.preferredHeight: 16 }
                            SkeletonBar { theme: root.theme; active: !root.weather.current && root.weather.loading; Layout.preferredWidth: 24; Layout.preferredHeight: 24; radius: 12 }
                            SkeletonBar { theme: root.theme; active: !root.weather.current && root.weather.loading; Layout.preferredWidth: 38; Layout.preferredHeight: 14 }
                            SkeletonBar { theme: root.theme; active: !root.weather.current && root.weather.loading; Layout.fillWidth: true; Layout.preferredHeight: 9; radius: 5 }
                        }
                    }
                }
            }
        }

        // Hourly Skeleton Strip while loading
        Rectangle {
            Layout.fillWidth: true
            visible: !root.pickingLocation && !root.weather.current && root.weather.loading
            implicitHeight: 156
            radius: 28
            color: root.theme.surfaceContainerHigh

            RowLayout {
                anchors { fill: parent; margins: 12 }
                spacing: 6
                Repeater {
                    model: 8
                    Rectangle {
                        required property int index
                        Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true
                        radius: 20
                        color: index === 0 ? Qt.alpha(root.theme.primary, 0.16) : "transparent"
                        Column {
                            anchors.centerIn: parent
                            spacing: 10
                            SkeletonBar { theme: root.theme; active: !root.weather.current && root.weather.loading; anchors.horizontalCenter: parent.horizontalCenter; width: 44; height: 14 }
                            SkeletonBar { theme: root.theme; active: !root.weather.current && root.weather.loading; anchors.horizontalCenter: parent.horizontalCenter; width: 24; height: 24; radius: 12 }
                            SkeletonBar { theme: root.theme; active: !root.weather.current && root.weather.loading; anchors.horizontalCenter: parent.horizontalCenter; width: 32; height: 20 }
                            SkeletonBar { theme: root.theme; active: !root.weather.current && root.weather.loading; anchors.horizontalCenter: parent.horizontalCenter; width: 34; height: 12 }
                        }
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            visible: !root.pickingLocation && !!root.weather.current && root.weather.hourlySlots.length > 0
            implicitHeight: 156
            radius: 28
            color: root.theme.surfaceContainerHigh

            RowLayout {
                anchors { fill: parent; margins: 12 }
                spacing: 6

                Repeater {
                    model: root.weather.hourlySlots
                    Rectangle {
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.fillHeight: true
                        radius: 20
                        color: modelData.isNow ? root.theme.primary : "transparent"

                        Column {
                            anchors.centerIn: parent
                            spacing: 6

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: modelData.label
                                font.family: root.theme.fontFamily
                                font.features: root.theme.textFont.features
                                font.pixelSize: 18
                                font.weight: modelData.isNow ? Font.Bold : Font.DemiBold
                                color: modelData.isNow ? root.theme.primaryInk : root.theme.overviewSecondary
                            }

                            ShellIcon {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 26; height: 26
                                name: modelData.condition.symbol
                                tint: modelData.isNow ? root.theme.primaryInk : root.theme.weatherIconColor(modelData.condition.icon)
                            }

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: modelData.temp
                                font.family: root.theme.fontFamily
                                font.features: root.theme.textFont.features
                                font.pixelSize: 24
                                font.weight: Font.Bold
                                color: modelData.isNow ? root.theme.primaryInk : root.theme.overviewInk
                            }

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: modelData.precipText
                                font.family: root.theme.fontFamily
                                font.features: root.theme.textFont.features
                                font.pixelSize: 17
                                font.weight: Font.DemiBold
                                color: modelData.isNow
                                    ? Qt.alpha(root.theme.primaryInk, 0.78)
                                    : modelData.precip >= 20 ? root.theme.secondaryRole : Qt.alpha(root.theme.overviewSecondary, 0.45)
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            visible: !root.pickingLocation && !root.weather.loading && (root.weather.unavailable || !root.weather.current || root.weather.saveFailed)
            implicitHeight: statusRow.implicitHeight + 28
            radius: 22
            color: root.theme.surfaceContainerHigh
            RowLayout {
                id: statusRow
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 18; rightMargin: 14 }
                spacing: 12
                Text {
                    Layout.fillWidth: true
                    text: root.weather.saveFailed ? "Could not save the location"
                        : root.weather.current ? "Showing the last available forecast" : "Weather unavailable"
                    font: root.theme.textFont
                    color: root.theme.overviewSecondary
                    wrapMode: Text.Wrap
                }
                ShellButton {
                    theme: root.theme
                    text: "Retry"
                    radius: 19
                    implicitHeight: 38
                    color: root.theme.primaryContainer
                    textTint: root.theme.primaryContainerInk
                    onClicked: {
                        if (root.weather.saveFailed) root.weather.persist();
                        root.weather.refresh(true);
                    }
                }
            }
        }

        Text {
            Layout.fillWidth: true
            Layout.topMargin: 2
            visible: root.pickingLocation
            text: 'Location data by <a href="https://www.geonames.org/">GeoNames</a> · Weather data by <a href="https://open-meteo.com/en//license">Open-Meteo</a>'
            textFormat: Text.StyledText
            wrapMode: Text.WordWrap
            color: root.theme.secondary
            linkColor: root.theme.primary
            font.family: root.theme.fontFamily
            font.pixelSize: 17
            onLinkActivated: link => Qt.openUrlExternally(link)
        }
    }
}
