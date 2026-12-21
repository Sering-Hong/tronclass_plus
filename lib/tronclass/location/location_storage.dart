import 'package:tronclass/data/get_storage.dart';
import 'package:tronclass/tronclass/location/location_models.dart';

/// 键值存储抽象，便于单元测试注入内存实现
abstract class KeyValueStore {
  T? read<T>(String key);
  Future<void> write(String key, dynamic value);
}

/// 基于全局 [getStorage] 的默认持久化实现
class GetStorageKeyValueStore implements KeyValueStore {
  @override
  T? read<T>(String key) {
    final raw = getStorage.read<dynamic>(key);
    return raw is T ? raw : null;
  }

  @override
  Future<void> write(String key, dynamic value) {
    return getStorage.write(key, value);
  }
}

/// 纯内存键值存储，供单元测试使用
class InMemoryKeyValueStore implements KeyValueStore {
  final Map<String, dynamic> _data;

  InMemoryKeyValueStore([Map<String, dynamic>? initial])
    : _data = initial == null ? <String, dynamic>{} : Map.of(initial);

  @override
  T? read<T>(String key) {
    final value = _data[key];
    return value is T ? value : null;
  }

  @override
  Future<void> write(String key, dynamic value) async {
    _data[key] = value;
  }

  void clear() {
    _data.clear();
  }
}

/// 收藏位置与定位配置的持久化读写层
class LocationStorage {
  static int _idCounter = 0;

  final KeyValueStore _store;

  LocationStorage({KeyValueStore? store})
    : _store = store ?? GetStorageKeyValueStore();

  /// 统一排序规则：置顶优先，其次按更新时间倒序
  static List<SavedLocation> sortFavorites(List<SavedLocation> items) {
    final sorted = List<SavedLocation>.from(items);
    sorted.sort((a, b) {
      if (a.isPinned != b.isPinned) {
        return a.isPinned ? -1 : 1;
      }
      final updatedCmp = b.updatedAt.compareTo(a.updatedAt);
      if (updatedCmp != 0) return updatedCmp;
      final createdCmp = b.createdAt.compareTo(a.createdAt);
      if (createdCmp != 0) return createdCmp;
      return a.id.compareTo(b.id);
    });
    return sorted;
  }

  List<SavedLocation> loadFavorites() {
    try {
      final rawList = _store.read<List<dynamic>>(GetStorageKeys.savedLocations);
      if (rawList == null) return <SavedLocation>[];

      final parsed = <SavedLocation>[];
      final seenIds = <String>{};
      for (final entry in rawList) {
        if (entry is! Map) continue;
        final item = SavedLocation.fromJson(Map<String, dynamic>.from(entry));
        if (item == null || !seenIds.add(item.id)) continue;
        parsed.add(item);
      }
      return sortFavorites(parsed);
    } catch (_) {
      return <SavedLocation>[];
    }
  }

  Future<void> saveFavorites(List<SavedLocation> items) async {
    final jsonList = items.map((e) => e.toJson()).toList(growable: false);
    await _store.write(GetStorageKeys.savedLocations, jsonList);
  }

  ActiveLocationConfig loadConfig() {
    try {
      final raw = _store.read<Map<dynamic, dynamic>>(
        GetStorageKeys.activeLocationConfig,
      );
      if (raw == null) return const ActiveLocationConfig();
      return ActiveLocationConfig.fromJson(Map<String, dynamic>.from(raw));
    } catch (_) {
      return const ActiveLocationConfig();
    }
  }

  Future<void> saveConfig(ActiveLocationConfig config) async {
    await _store.write(GetStorageKeys.activeLocationConfig, config.toJson());
  }

  /// 生成单调递增且无碰撞的位置 ID
  String generateId() {
    _idCounter += 1;
    return 'loc_${DateTime.now().microsecondsSinceEpoch}_$_idCounter';
  }
}
