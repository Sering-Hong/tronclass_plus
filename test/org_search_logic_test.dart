import 'package:flutter_test/flutter_test.dart';
import 'package:tronclass/auth/org_search_logic.dart';
import 'package:tronclass/data/model/tron_org.dart';
import 'package:tronclass/data/org_store.dart';

TronOrg school(int id, String name, String apiUrl) =>
    TronOrg(id: id, orgName: name, apiUrl: apiUrl);

void main() {
  test('搜索桂林时补上桂电，同时保留机构库返回的其他大学', () {
    final remote = [
      school(101, '清华大学', 'https://tronclass.example.edu.cn'),
      school(102, '北京大学', 'https://pku.example.edu.cn'),
    ];
    final merged = mergeOrgSearchResults(keyword: '桂林', remote: remote);
    expect(merged.map((org) => org.orgName), ['桂林电子科技大学', '清华大学', '北京大学']);
  });

  test('机构库已返回桂电时去重，其他大学仍全部保留', () {
    final merged = mergeOrgSearchResults(
      keyword: '桂电',
      remote: [
        AppOrg.guet,
        school(101, '清华大学', 'https://tronclass.example.edu.cn'),
      ],
    );
    expect(merged.map((org) => org.orgName), ['桂林电子科技大学', '清华大学']);
  });

  test('搜索其他学校时不额外塞入桂电', () {
    final remote = [school(101, '清华大学', 'https://tronclass.example.edu.cn')];
    final merged = mergeOrgSearchResults(keyword: '清华', remote: remote);
    expect(merged.map((org) => org.orgName), ['清华大学']);
  });
}
