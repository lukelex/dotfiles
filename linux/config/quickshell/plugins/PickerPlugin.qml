import QtQml

QtObject {
  required property string name
  required property string keyword
  required property string description
  required property string icon
  property list<string> aliases
  property list<string> keywords
  property bool globalSearch: false
  property var matchesGlobal: text => true

  // query(text, respond) may return a cancellation function. Only activate
  // performs the selected action. Inline plugins own the handoff on submit.
  property bool keepOpen: false
  required property var query
  required property var activate
  default property list<QtObject> children
}
