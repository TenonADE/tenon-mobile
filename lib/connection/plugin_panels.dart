part of 'daemon_client.dart';

/// 连接内的插件面板通信。换连接时不把旧 streamId 重发到新连接。
class PluginPanels {
  PluginPanels(this._connection);

  final Connection _connection;
  final _events = StreamController<Message>.broadcast(sync: true);

  Stream<Message> get events => _events.stream;

  void receive(Message event) => _events.add(event);

  void dispose() => unawaited(_events.close());

  // 同一连接在 daemon 上只有一份订阅。平板切到用量页时，右栏的面板可能仍在。
  int _watchers = 0;

  Future<PluginList> watch() {
    _watchers++;
    return _connection.request(const ListPlugins(subscribe: true), newRequestId());
  }

  void unwatch() {
    if (--_watchers == 0) _connection.request<PluginList>(const ListPlugins(subscribe: false), newRequestId()).ignore();
  }

  Future<PluginPanelOpened> open(OpenPluginPanel command) => _connection.request(command, newRequestId());

  Future<Ok> send(String stream, Object? payload) =>
      _connection.request(PluginPanelMessage(streamId: stream, payload: payload), newRequestId());

  void credit(String stream, int count) {
    if (!_events.isClosed) _connection.send(Credit(streamId: stream, credit: count));
  }

  void detach(String stream) {
    _connection.request<Ok>(Unsubscribe(streamId: stream), newRequestId()).ignore();
  }

  void close(String stream) {
    _connection.request<Ok>(ClosePluginPanel(streamId: stream), newRequestId()).ignore();
  }
}
