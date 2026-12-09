/*
 * Copyright (c) 2026 gravesxe
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

// Small pill above the bar showing the file type ("File type  JPG").
// Clicking it opens the picker, which changes the type for this screenshot.

import QtQuick

Rectangle {
    id: root

    property var theme: null
    property string label: ""

    signal clicked()

    width: row.implicitWidth + 28
    height: 32
    radius: height / 2
    color: theme ? theme.barBackground : "transparent"
    border.color: mouse.containsMouse && theme ? theme.accent : (theme ? theme.barBorder : "transparent")
    border.width: 1

    Row {
        id: row

        anchors.centerIn: parent
        spacing: 8

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "File type"
            color: root.theme ? root.theme.barText : "white"
            font.pixelSize: 13
            font.weight: Font.Medium
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.label
            color: root.theme ? root.theme.accent : "white"
            font.pixelSize: 13
            font.weight: Font.Bold
        }

    }

    MouseArea {
        id: mouse

        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            tip.dismiss();
            root.clicked();
        }
    }

    HoverTip {
        id: tip

        theme: root.theme
        title: "File type"
        key: "F"
        description: "The type for this screenshot, saved and copied. Click to change it. The default comes from config.toml."
        hovering: mouse.containsMouse
    }

    Behavior on border.color {
        enabled: root.theme ? root.theme.animations : false

        ColorAnimation {
            duration: 150
        }

    }

}
