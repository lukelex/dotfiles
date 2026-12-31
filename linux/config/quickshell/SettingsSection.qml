pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design
import QtQuick.Layouts
import QtQuick.Controls.Basic as Controls

Rectangle {
  id: subsection
  required property var controller
  required property string title
  property int titleSize: Design.typography.section
  required property string iconName
  property Component headerIcon
  property Component headerActions
  property string description: ""
  property string searchKey: ""
  property bool expandOnSearch: true
  readonly property alias heading: subsectionHeader
  readonly property alias body: subsectionBody
  property string summary: ""
  property bool collapsible: false
  property bool expanded: true
  property bool framed: true
  property string statusText: ""
  property bool statusError: false
  default property alias contents: subsectionBody.data
  signal toggled()
  implicitHeight: subsectionContent.implicitHeight + Design.spacing.card * 2
  radius: Design.radius.card
  color: framed ? controller.controlSurface : "transparent"
  border.width: activeFocus ? Design.stroke.focus : framed ? 1 : 0
  border.color: activeFocus ? controller.controlActiveIcon : controller.controlSurfaceBorder
  GridLayout {
    id: subsectionContent
    columns: 2
    anchors.fill: parent
    anchors.margins: Design.spacing.card
    columnSpacing: Design.spacing.small
    rowSpacing: Design.spacing.card
    Controls.Button {
      id: subsectionHeader
      Layout.columnSpan: subsection.headerActions ? 1 : 2
      Layout.fillWidth: true
      padding: 0
      horizontalPadding: subsection.collapsible ? Design.spacing.small : 0
      implicitHeight: Math.max(Design.panel.headerHeight, contentItem.implicitHeight)
      enabled: subsection.collapsible
      Accessible.name: subsection.title
      Accessible.description: [subsection.description, summaryLabel.text].filter(Boolean).join(". ")
      Accessible.role: subsection.collapsible ? Accessible.Button : Accessible.Heading
      Accessible.checkable: subsection.collapsible
      Accessible.checked: subsection.expanded
      onClicked: subsection.toggled()
      contentItem: RowLayout {
        spacing: Design.spacing.related
        LucideIcon {
          visible: !subsection.headerIcon
          Layout.preferredWidth: Design.icon.section
          Layout.preferredHeight: Design.icon.section
          source: subsection.controller.icon(subsection.iconName)
          color: subsection.controller.controlActiveIcon
        }
        Loader {
          Layout.preferredWidth: (item as Item)?.implicitWidth || Design.icon.section
          Layout.preferredHeight: Design.icon.section
          visible: !!subsection.headerIcon
          sourceComponent: subsection.headerIcon
        }
        GridLayout {
          Layout.fillWidth: true
          columns: width >= titleLabel.implicitWidth + summaryLabel.implicitWidth + columnSpacing ? 2 : 1
          columnSpacing: Design.spacing.row
          rowSpacing: Design.spacing.tight
          Text {
            id: titleLabel
            Layout.fillWidth: true
            text: subsection.title
            font.family: subsection.controller.fontFamily
            font.pixelSize: subsection.titleSize
            font.bold: true
            color: subsection.controller.controlPrimaryText
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
          }
          Text {
            id: summaryLabel
            Layout.fillWidth: parent.columns === 1
            visible: text !== ""
            text: subsection.expanded ? "" : subsection.summary
            font.family: subsection.controller.fontFamily
            font.pixelSize: Design.typography.body
            color: subsection.controller.controlSecondaryText
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
          }
        }
        LucideIcon {
          Layout.preferredWidth: Design.icon.header
          Layout.preferredHeight: Design.icon.header
          visible: subsection.collapsible
          source: subsection.controller.icon("chevron-right")
          rotation: subsection.expanded ? 90 : 0
          color: subsection.controller.controlSecondaryText
        }
      }
      background: Rectangle {
        radius: Design.radius.control
        color: subsectionHeader.hovered ? subsection.controller.controlHover : "transparent"
        border.width: subsectionHeader.visualFocus ? Design.stroke.focus : 0
        border.color: subsection.controller.controlActiveIcon
      }
    }
    Loader {
      visible: active
      active: !!subsection.headerActions
      sourceComponent: subsection.headerActions
    }
    Rectangle {
      Layout.columnSpan: 2
      Layout.fillWidth: true
      implicitHeight: 1
      visible: subsection.expanded
      color: subsection.controller.controlSurfaceBorder
    }
    ColumnLayout {
      id: subsectionBody
      Layout.columnSpan: 2
      Layout.fillWidth: true
      visible: subsection.expanded
      spacing: Design.spacing.row
    }
    Text {
      Layout.columnSpan: 2
      Layout.fillWidth: true
      visible: subsection.statusText !== ""
      text: subsection.statusText
      textFormat: Text.PlainText
      wrapMode: Text.Wrap
      font.family: subsection.controller.fontFamily
      font.pixelSize: Design.typography.body
      color: subsection.statusError ? subsection.controller.controlWarningText : subsection.controller.controlSecondaryText
    }
  }
}
