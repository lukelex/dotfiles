#pragma once

#include <QLocalServer>
#include <QLocalSocket>
#include <QJsonDocument>
#include <QJsonObject>
#include <sys/socket.h>
#include <unistd.h>

// One live renderer owns the desktop subscriptions. Other renderers can
// only read presentation data, never send commands or authentication state.
class StatusFeed {
  QLocalServer server;
  QLocalSocket reader;
  QJsonObject latest;
  QObject *scene;
  static bool local(QLocalSocket *socket) {
    ucred peer{};
    socklen_t size = sizeof(peer);
    return getsockopt(socket->socketDescriptor(), SOL_SOCKET, SO_PEERCRED, &peer, &size) == 0
      && peer.uid == getuid();
  }
  void send(QLocalSocket *socket) {
    if (socket->bytesToWrite() > 65536) {
      socket->abort();
      return;
    }
    socket->write(QJsonDocument(latest).toJson(QJsonDocument::Compact) + '\n');
  }
public:
  explicit StatusFeed(QObject *root) : scene(root) {}
  ~StatusFeed() { reader.disconnect(); }

  void publish(const char *key, const QVariant &value) {
    const auto next = QJsonValue::fromVariant(value);
    if (latest.value(key) == next) return;
    scene->setProperty(key, value);
    latest.insert(key, next);
    for (auto *client : server.findChildren<QLocalSocket *>(Qt::FindDirectChildrenOnly))
      if (client->state() == QLocalSocket::ConnectedState && local(client)) send(client);
  }

  // Abstract sockets vanish on exit, including SIGKILL. Fall back to
  // independent collection if the owner disappears or IPC is unavailable.
  void start(std::function<void()> collect) {
    const auto id = qEnvironmentVariable("QS_LOCK_FEED");
    if (id.isEmpty()) return collect();
    const auto name = QString("qs-lock-%1-%2").arg(getuid()).arg(id);
    server.setSocketOptions(QLocalServer::AbstractNamespaceOption);
    if (server.listen(name)) {
      QObject::connect(&server, &QLocalServer::newConnection, [this] {
        while (auto *client = server.nextPendingConnection()) {
          QObject::connect(client, &QLocalSocket::disconnected, client, &QObject::deleteLater);
          client->setReadBufferSize(1);
          if (!local(client)) client->abort();
          else send(client);
        }
      });
      return collect();
    }
    reader.setSocketOptions(QLocalSocket::AbstractNamespaceOption);
    reader.setReadBufferSize(65536);
    QObject::connect(&reader, &QLocalSocket::readyRead, [this] {
      while (reader.canReadLine()) {
        const auto data = QJsonDocument::fromJson(reader.readLine()).object();
        for (auto key : {"widgets", "cameraActive", "microphoneActive"})
          if (data.contains(key)) scene->setProperty(key, data.value(key).toVariant());
      }
    });
    reader.connectToServer(name, QIODevice::ReadOnly);
    if (!reader.waitForConnected(10) || !local(&reader)) {
      reader.abort();
      return collect();
    }
    QObject::connect(&reader, &QLocalSocket::disconnected, scene, collect);
  }
};
