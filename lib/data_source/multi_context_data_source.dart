import 'card_list_data_source.dart';

class DataContext {
  final String id;
  final String name;
  final String? description;
  const DataContext({required this.id, required this.name, this.description});
}

abstract class MultiContextDataSource implements CardListDataSource {
  Future<List<DataContext>> loadContexts();
  /// Where this throws, the engine leaves its screen on the context it was on, so
  /// the data source should stay there too.
  Future<void> switchContext(String contextId);
  DataContext get currentContext;
}
