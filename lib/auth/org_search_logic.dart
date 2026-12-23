import 'package:tronclass/data/model/tron_org.dart';
import 'package:tronclass/data/org_store.dart';

/// “其他学校登录”的本地兜底学校。只补桂电，不限制畅课机构库返回的
/// 其他学校；搜索“桂林”时即使机构库暂时失败也能选到桂电。
const orgSearchFallbacks = <TronOrg>[AppOrg.guet];

List<TronOrg> localOrgMatches(
  String keyword, {
  List<TronOrg> local = orgSearchFallbacks,
}) {
  final k = keyword.trim().toLowerCase();
  if (k.isEmpty) return const [];
  return local.where((org) {
    if (org.orgName.toLowerCase().contains(k)) return true;
    if (org == AppOrg.guet) return k == 'guet' || k == '桂电';
    return false;
  }).toList();
}

/// 先放本地兜底命中项，再原样保留机构库返回的全部学校并去重。
List<TronOrg> mergeOrgSearchResults({
  required String keyword,
  required List<TronOrg> remote,
  List<TronOrg> local = orgSearchFallbacks,
}) {
  final merged = <TronOrg>[];
  final seen = <String>{};
  for (final org in [...localOrgMatches(keyword, local: local), ...remote]) {
    final key = '${org.id}|${org.apiUrl}';
    if (seen.add(key)) merged.add(org);
  }
  return merged;
}
