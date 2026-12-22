pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as Controls

Row {
  id: level
  required property var controller
  required property var service
  required property var node
  required property string deviceName
  property bool microphone: false
  property bool showLabel: false
  readonly property bool available: !!node?.ready && !!node.audio
  readonly property bool muted: available && node.audio.muted
  readonly property string title: deviceName + (microphone ? " microphone" : " output")
  visible: available
  enabled: available && !service.busy
  height: 34
  spacing: 6

  SettingsButton {
    id: mute
    controller: level.controller
    width: 34
    height: 34
    quiet: true
    iconName: level.microphone ? (level.muted ? "mic-off" : "mic") : (level.muted ? "volume-x" : "volume-2")
    description: (level.muted ? "Unmute " : "Mute ") + level.title
    enabled: !level.microphone || !level.service.allMicrophonesMuteRequested
    property var captured: null
    onPressed: captured = level.node
    onClicked: {
      if (captured !== level.node || !level.available) return
      if (level.microphone && level.service.defaultMicrophone === captured)
        level.service.setMicrophoneMuted(!level.muted)
      else
        captured.audio.muted = !level.muted
    }
  }
  Text {
    id: caption
    visible: level.showLabel && level.width >= 300
    width: 88
    height: parent.height
    verticalAlignment: Text.AlignVCenter
    font.family: level.controller.fontFamily
    font.pixelSize: 12
    color: level.controller.controlSecondaryText
    text: level.microphone ? "Microphone" : "Output"
  }
  Controls.Slider {
    id: slider
    width: Math.max(1, level.width - mute.width - percent.width - 2 * level.spacing
      - (caption.visible ? caption.width + level.spacing : 0))
    height: 34
    from: 0
    to: 100
    stepSize: 1
    value: level.available ? level.node.audio.volume * 100 : 0
    Accessible.name: level.title + " volume"
    property var captured: null
    onPressedChanged: if (pressed) captured = level.node
    onMoved: {
      if (level.available && (!pressed || captured === level.node))
        level.node.audio.volume = value / 100
    }
    background: Rectangle {
      x: slider.leftPadding
      y: (slider.height - height) / 2
      width: slider.availableWidth
      height: 6
      radius: 3
      color: level.controller.controlSliderTrack
      Rectangle {
        width: slider.visualPosition * parent.width
        height: parent.height
        radius: 3
        color: level.controller.controlSliderFill
      }
    }
    handle: Rectangle {
      x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - width)
      y: (slider.height - height) / 2
      width: 14
      height: 14
      radius: 7
      color: level.controller.controlSliderFill
      border.width: slider.visualFocus ? 2 : 0
      border.color: level.controller.controlActiveIcon
    }
  }
  Text {
    id: percent
    width: 44
    height: parent.height
    horizontalAlignment: Text.AlignRight
    verticalAlignment: Text.AlignVCenter
    font.family: level.controller.fontFamily
    font.pixelSize: 12
    color: level.controller.controlSecondaryText
    text: level.available ? Math.round(level.node.audio.volume * 100) + "%" : ""
  }
}
