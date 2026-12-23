import 'package:music_recommender/api.dart';
import 'package:music_recommender/external_search.dart';

/// Deterministic in-memory [ExternalSearchService] used only by tests.
class FakeExternalSearchService extends ExternalSearchService {
  FakeExternalSearchService({this.results = const <Track>[], this.failure});

  final List<Track> results;
  final Object? failure;
  final List<String> queries = <String>[];

  @override
  Future<List<Track>> search(String query) async {
    queries.add(query);
    final error = failure;
    if (error != null) {
      throw error;
    }
    return results;
  }
}
