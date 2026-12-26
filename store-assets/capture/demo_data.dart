// Copyright (C) 2026  Paolo Santucci
//
// This file is part of Métra.
//
// Métra is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published
// by the Free Software Foundation, either version 3 of the License,
// or (at your option) any later version.
//
// Métra is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with Métra. If not, see <https://www.gnu.org/licenses/>.

import 'package:metra/domain/entities/daily_log_entity.dart';
import 'package:metra/domain/entities/flow_intensity.dart';
import 'package:metra/domain/entities/flow_type.dart';
import 'package:metra/domain/entities/pain_symptom_data.dart';
import 'package:metra/domain/entities/pain_symptom_type.dart';
import 'package:metra/domain/services/csv_codec.dart';

// Invented data: six complete cycles and the current one, on its 26th day, so
// that the calendar shows both the last period and the forecast window.

const _backPain = PainSymptomType.backPain;
const _headache = PainSymptomType.headache;
const _bloating = PainSymptomType.bloating;
const _fatigue = PainSymptomType.fatigue;
const _nausea = PainSymptomType.nausea;
const _breast = PainSymptomType.breastTenderness;

const _light = FlowIntensity.light;
const _medium = FlowIntensity.medium;
const _heavy = FlowIntensity.heavy;

typedef _Day = ({
  int offset,
  FlowIntensity? flow,
  int pain,
  List<PainSymptomType> symptoms,
  String? it,
  String? en,
});

_Day _day(
  int offset, {
  FlowIntensity? flow,
  int pain = 0,
  List<PainSymptomType> symptoms = const [],
  String? it,
  String? en,
}) =>
    (
      offset: offset,
      flow: flow,
      pain: pain,
      symptoms: symptoms,
      it: it,
      en: en
    );

// Oldest first; `length` is the distance to the next cycle.
final List<({int length, List<_Day> days})> _cycles = [
  (
    length: 28,
    days: [
      _day(0, flow: _medium, pain: 2, symptoms: [_backPain]),
      _day(1, flow: _heavy, pain: 2, symptoms: [_backPain, _fatigue]),
      _day(2, flow: _medium, pain: 1),
      _day(3, flow: _light),
      _day(4, flow: _light),
      _day(24, pain: 1, symptoms: [_bloating]),
    ],
  ),
  (
    length: 30,
    days: [
      _day(
        0,
        flow: _medium,
        pain: 1,
        symptoms: [_headache],
        it: 'Mal di testa passato dopo una passeggiata.',
        en: 'Headache gone after a walk.',
      ),
      _day(1, flow: _medium, pain: 1, symptoms: [_headache]),
      _day(2, flow: _medium),
      _day(3, flow: _light),
      _day(4, flow: _light),
    ],
  ),
  (
    length: 29,
    days: [
      _day(0, flow: _light, pain: 1, symptoms: [_fatigue]),
      _day(1, flow: _heavy, pain: 2, symptoms: [_backPain, _nausea]),
      _day(2, flow: _medium, pain: 2, symptoms: [_backPain]),
      _day(3, flow: _light),
    ],
  ),
  (
    length: 27,
    days: [
      _day(0, flow: _medium, pain: 1, symptoms: [_headache, _fatigue]),
      _day(1, flow: _medium, pain: 1),
      _day(
        2,
        flow: _medium,
        it: 'Dormito bene, più energia.',
        en: 'Slept well, more energy.',
      ),
      _day(3, flow: _light),
      _day(4, flow: _light),
    ],
  ),
  (
    length: 30,
    days: [
      _day(0, flow: _medium, pain: 2, symptoms: [_backPain, _bloating]),
      _day(1, flow: _heavy, pain: 2, symptoms: [_headache]),
      _day(2, flow: _heavy, pain: 1),
      _day(3, flow: _medium),
      _day(4, flow: _light),
      _day(5, flow: _light),
    ],
  ),
  (
    length: 29,
    days: [
      _day(
        0,
        flow: _light,
        pain: 2,
        symptoms: [_fatigue],
        it: 'Borsa dell’acqua calda e un libro.',
        en: 'Hot water bottle and a book.',
      ),
      _day(1, flow: _medium, pain: 2, symptoms: [_backPain, _headache]),
      _day(2, flow: _medium, pain: 1),
      _day(3, flow: _light),
      _day(4, flow: _light),
      _day(26, pain: 1, symptoms: [_breast]),
    ],
  ),
  (
    length: 0,
    days: [
      _day(0, flow: _medium, pain: 1, symptoms: [_fatigue]),
      _day(
        1,
        flow: _medium,
        pain: 2,
        symptoms: [_headache, _backPain],
        it: 'Giornata lenta. Tisana e a letto presto.',
        en: 'Slow day. Herbal tea and early to bed.',
      ),
      _day(2, flow: _medium, pain: 1),
      _day(3, flow: _light),
      _day(4, flow: _light),
      _day(
        13,
        it: 'Tanta energia, corsa al parco.',
        en: 'Lots of energy, run in the park.',
      ),
      _day(20, symptoms: [_headache]),
      _day(
        25,
        pain: 1,
        symptoms: [_bloating, _fatigue],
        it: 'Un po’ stanca, ma serena.',
        en: 'A little tired, but calm.',
      ),
    ],
  ),
];

DateTime _currentStart(DateTime today) =>
    today.subtract(const Duration(days: 25));

/// The day opened in the entry form: second day of the current cycle.
DateTime demoEntryDay(DateTime today) =>
    _currentStart(today).add(const Duration(days: 1));

List<DailyLogRow> demoRows(DateTime today, {required bool italian}) {
  final total = _cycles.fold(0, (sum, cycle) => sum + cycle.length);
  var start = _currentStart(today).subtract(Duration(days: total));
  final rows = <DailyLogRow>[];
  for (final cycle in _cycles) {
    for (final day in cycle.days) {
      final note = italian ? day.it : day.en;
      rows.add(
        DailyLogRow(
          log: DailyLogEntity(
            date: start.add(Duration(days: day.offset)),
            flowType: day.flow == null ? null : FlowType.mestruazioni,
            flowIntensity: day.flow,
            painEnabled: day.pain > 0 || day.symptoms.isNotEmpty,
            painIntensity: day.pain > 0 ? day.pain : null,
            notesEnabled: note != null,
            notes: note,
          ),
          symptoms: [
            for (final type in day.symptoms) PainSymptomData(symptomType: type),
          ],
        ),
      );
    }
    start = start.add(Duration(days: cycle.length));
  }
  return rows;
}
