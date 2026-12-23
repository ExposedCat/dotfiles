import QtQuick

QtObject {
    readonly property int panelHeight: 30
    readonly property int panelGap: 8
    readonly property int panelWing: 12
    readonly property int notificationWidth: 560
    readonly property int screenCornerRadius: 16
    readonly property string fontFamily: "Adwaita Sans"
    readonly property int fontWeight: Font.Normal
    readonly property int bodySize: 20
    readonly property int smallSize: bodySize
    readonly property font textFont: Qt.font({family: fontFamily, pixelSize: bodySize, weight: fontWeight, features: {"tnum": 1}})
    readonly property color focusColor: "#efd2cc"
    property color background: "#1b191b"
    property color surface: "#302d30"
    property color hover: "#3d393d"
    property color border: "#4d474c"
    property color text: "#f4f0ef"
    property color secondary: "#c4bcbd"
    property color accent: "#efd2cc"
    property color green: "#c4d7a4"
    property color red: "#eba8ad"
    property color amber: "#f2d5b3"
}
