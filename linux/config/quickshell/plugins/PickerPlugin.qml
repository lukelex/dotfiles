import QtQml

QtObject {
  required property string name
  required property string keyword
  required property string description
  required property string icon
  property list<string> aliases

  // query(text, respond) may return a cancellation function. Only activate
  // performs the selected action, after the picker releases keyboard focus.
  required property var query
  required property var activate
  default property list<QtObject> children
}
