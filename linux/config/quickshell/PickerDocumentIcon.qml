import QtQuick

Item {
  id: document
  required property string filename
  readonly property string extension: filename.slice(filename.lastIndexOf(".") + 1).toUpperCase()
  readonly property string label: {
    if (filename.lastIndexOf(".") <= 0) return ""
    switch (extension) {
    case "DOCX": case "DOCM": return "DOC"
    case "XLSX": case "XLSM": return "XLS"
    case "PPTX": case "PPTM": return "PPT"
    case "MARKDOWN": return "MD"
    case "DOC": case "ODT": case "RTF":
    case "XLS": case "ODS": case "CSV":
    case "PPT": case "ODP": case "TXT": case "MD":
      return extension
    default: return ""
    }
  }
  visible: label !== ""

  Image {
    anchors.fill: parent
    source: document.label ? Qt.resolvedUrl("document.svg") : ""
    sourceSize: Qt.size(width, height)
  }
  Rectangle {
    anchors.horizontalCenter: parent.horizontalCenter
    y: parent.height * 9 / 24
    width: parent.width * 22 / 24
    height: parent.height / 2
    radius: parent.width / 12
    color: {
      switch (document.label) {
      case "DOC": case "ODT": case "RTF": return "#2355ab"
      case "XLS": case "ODS": case "CSV": return "#167044"
      case "PPT": case "ODP": return "#b74314"
      default: return "#48566c"
      }
    }
    Text {
      anchors.fill: parent
      text: document.label
      color: "white"
      font.bold: true
      font.pixelSize: Math.round(parent.height * 0.8)
      fontSizeMode: Text.Fit
      minimumPixelSize: 6
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
    }
  }
}
