import QtQuick

ShellTheme {
    background: "#242224"
    surface: "#302d30"
    hover: "#3d393d"
    border: "#524c50"
    text: "#f4f0ef"
    secondary: "#c4bcbd"
    accent: "#efd2cc"
    green: "#c4d7a4"
    red: "#eba8ad"
    amber: "#f2d5b3"

    readonly property color sheetSurface: "#211f22"
    readonly property color compactSurface: "#3a3235"
    readonly property color compactChipSurface: "#52474b"
    readonly property color compactInk: "#f6f1ef"
    readonly property color surfaceContainer: "#211f22"
    readonly property color surfaceContainerHigh: "#322f33"
    readonly property color surfaceContainerHighest: "#423e43"
    readonly property color primary: "#efd2cc"
    readonly property color primaryInk: "#3d2120"
    readonly property color primaryContainer: "#593e3e"
    readonly property color primaryContainerInk: "#faece9"
    readonly property color secondaryRole: "#e8c6d2"
    readonly property color secondaryInk: "#3e1e2b"
    readonly property color secondaryContainer: "#392f36"
    readonly property color secondaryContainerInk: "#f5ebf0"
    readonly property color tertiary: "#f2d5b3"
    readonly property color tertiaryInk: "#3f2912"
    readonly property color tertiaryContainer: "#352f32"
    readonly property color tertiaryContainerInk: "#f5efed"
    readonly property color errorRole: "#eba8ad"
    readonly property color errorInk: "#45181e"
    readonly property color errorContainer: "#582f34"
    readonly property color errorContainerInk: "#fadfe2"
    readonly property color greenInk: "#1e2e16"
    readonly property color weatherBadge: "#f0cfa8"
    readonly property color weatherBadgeInk: "#3d2610"

    readonly property int overviewInset: 22
    readonly property real overviewRadius: 36
    readonly property int overviewGap: 14
    readonly property real overviewTileRadius: 28
    readonly property int overviewControlSize: 68
    readonly property int overviewControlPadding: 0
    readonly property int overviewControlGap: 10
    readonly property real overviewControlRadius: 19
    readonly property int overviewControlIconSize: 25

    readonly property color glassTop: "#211f22"
    readonly property color glassBottom: "#211f22"
    readonly property color overviewRim: "transparent"
    readonly property color overviewHighlight: "transparent"
    readonly property color overviewShadow: "#280a080a"
    readonly property color overviewGlow: "#423e43"
    readonly property color overviewMiddle: "#322f33"
    readonly property color overviewBase: "#211f22"
    readonly property var overviewGradient: []
    readonly property var popupGradients: ({
        mixer: [], weather: [], calendar: [], ethernet: [], vpn: [], camera: [],
        media: [], power: [], bluetooth: [], system: [], notifications: [],
        launcher: [], clipboard: [], tray: [], share: [], apps: [],
        access: [], credentials: [], authentication: []
    })

    readonly property color overviewInk: "#f4f0ef"
    readonly property color overviewSecondary: "#c4bcbd"
    readonly property color overviewAccent: "#efd2cc"
    readonly property color overviewDot: "#66c4bcbd"
    readonly property color overviewControls: "#322f33"
    readonly property color overviewButton: "#322f33"
    readonly property color overviewButtonHover: "#423e43"
    readonly property color overviewPowerFill: "#582f34"
    readonly property color overviewPowerInk: "#fadfe2"
    readonly property color weatherTileTop: "#352f32"
    readonly property color weatherTileMiddle: "#352f32"
    readonly property color weatherTileBottom: "#352f32"
    readonly property var weatherGlassStops: [[0, tertiaryContainer], [1, tertiaryContainer]]
    readonly property var compactGlassStops: [[0, compactSurface], [1, compactSurface]]
    readonly property color glassHighlight: "transparent"
    readonly property var notificationGlassStops: [
        [[0, "#322f33"], [1, "#322f33"]],
        [[0, "#2c292d"], [1, "#2c292d"]],
        [[0, "#272428"], [1, "#272428"]]
    ]
    readonly property var selectedGlassStops: [[0, primaryContainer], [1, primaryContainer]]
    readonly property color selectedGlassInk: "#faece9"
    readonly property color weatherAccent: "#f5efed"
    readonly property color weatherCondition: "#d8d0ce"

    function weatherBadgeStyle(symbol): var {
        switch (symbol) {
        case "sun":
            return {shape: "sunny12", fill: "#f0cfa8", ink: "#3d2610", radial: true, offsetY: 0};
        case "cloud-sun":
            return {shape: "cookie8", fill: "#ecd2bd", ink: "#3d2817", radial: true, offsetY: 0};
        case "moon":
        case "cloud-moon":
            return {shape: "squircle", fill: "#d8c5e3", ink: "#2f1f3a", radial: false, offsetY: 0};
        case "cloud":
        case "cloud-fog":
            return {shape: "clover4", fill: "#cfc8ce", ink: "#2d292e", radial: false, offsetY: 0};
        case "cloud-rain":
        case "cloud-drizzle":
        case "cloud-hail":
            return {shape: "drop", fill: "#b9d2eb", ink: "#162d45", radial: false, offsetY: 0.06};
        case "cloud-snow":
            return {shape: "flower6", fill: "#dce6f2", ink: "#1b2f45", radial: true, offsetY: 0};
        case "cloud-lightning":
            return {shape: "burst8", fill: "#eba8ad", ink: "#45181e", radial: true, offsetY: 0};
        default:
            return {shape: "cookie8", fill: weatherBadge, ink: weatherBadgeInk, radial: true, offsetY: 0};
        }
    }

    function weatherIconColor(name): color {
        if (name.includes("-night")) return "#e8c6d2";
        if (name.includes("clear") || name.includes("few-clouds")) return "#f2d5b3";
        if (name.includes("snow")) return "#ece8ef";
        if (name.includes("showers") || name.includes("rain")) return "#c7d4e6";
        if (name.includes("storm")) return "#eba8ad";
        return "#d8d0ce";
    }
}
