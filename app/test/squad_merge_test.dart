import 'package:flutter_test/flutter_test.dart';
import 'package:movx/models.dart';
import 'package:movx/squad_repository.dart';

Bowler b(String id, String alias, [int? v]) => Bowler(id: id, alias: alias)..version = v;

void main() {
  String names(List<Bowler> l) => (l.map((x) => '${x.id}:${x.alias}').toList()..sort()).join(' ');

  test('full pull: server wins, rows deleted elsewhere go, waiting changes stay', () {
    final local = [b('1', 'old'), b('2', 'gone'), b('3', 'mine')];
    SquadRepository.merge(local, [b('1', 'new'), b('3', 'server')], (x) => x.id, {'3'}, replace: true);
    expect(names(local), '1:new 3:mine');
  });

  test('delta pull: only changed rows are replaced, nothing is removed', () {
    final local = [b('1', 'a'), b('2', 'b'), b('3', 'mine')];
    SquadRepository.merge(local, [b('2', 'B'), b('4', 'D'), b('3', 'server')], (x) => x.id, {'3'}, replace: false);
    expect(names(local), '1:a 2:B 3:mine 4:D');
  });

  test('the row version survives a save and load', () {
    expect(Bowler.fromJson(b('1', 'a', 7).toJson()).version, 7);
    expect(b('1', 'a').toJson().containsKey('version'), isFalse);
    final s = NetSession(id: 's', startedAt: DateTime(2026))..version = 3;
    expect(NetSession.fromJson(s.toJson()).version, 3);
  });
}
