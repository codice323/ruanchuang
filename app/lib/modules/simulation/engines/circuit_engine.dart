import 'dart:math' as math;

import 'mechanics_engine.dart';

enum CircuitComponentType {
  voltageSource,
  switchComp,
  resistor,
  rheostat,
  bulb,
  ammeter,
  voltmeter,
  wire,
}

class CircuitElement {
  final String id;
  final CircuitComponentType type;
  final double x1;
  final double y1;
  final double x2;
  final double y2;
  double value; // Volts for voltageSource, Ohms for resistor/rheostat/bulb
  double maxValue; // Max Ohms for rheostat slider, or rated power (W) for bulb
  double internalResistanceOhm; // Optional internal resistance r for voltageSource
  bool isClosed; // For switchComp

  // Computed by DC solver
  double currentA = 0.0; // Positive from (x1,y1) -> (x2,y2)
  double voltageDropV = 0.0; // V(p1) - V(p2)
  double powerW = 0.0;

  CircuitElement({
    required this.id,
    required this.type,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    this.value = 0.0,
    this.maxValue = 0.0,
    this.internalResistanceOhm = 0.0,
    this.isClosed = true,
  });
}

/// Interactive CircuitJS1 Netlist Parser & Modified Nodal Analysis (MNA) DC Solver.
/// Supports `v` (DC voltage source), `s` (switch), `r` (resistor), `w` (wire).
class CircuitEngine {
  final List<CircuitElement> elements = [];
  final List<TelemetryPoint> currentHistory = [];

  double elapsedTime = 0.0;
  double electronPhase = 0.0;
  bool isRunning = true;

  double totalVoltageV = 0.0;
  double totalCurrentA = 0.0;
  double totalPowerW = 0.0;
  double equivalentResistanceOhm = double.infinity;

  CircuitEngine(String? netlist) {
    loadNetlist(netlist);
  }

  void loadNetlist(String? netlist) {
    elements.clear();
    currentHistory.clear();
    elapsedTime = 0.0;
    electronPhase = 0.0;

    final raw = (netlist == null || netlist.trim().isEmpty)
        ? '\$ 1 0.000005 10.20027730826997 50 5 43 5e-11\n'
            'v 160 320 160 160 0 0 40 12 0 0 0.5\n'
            's 160 160 288 160 0 0 false\n'
            'r 288 160 416 160 0 100\n'
            'r 416 160 416 320 0 200\n'
            'w 416 320 160 320 0'
        : netlist;

    int vCount = 0;
    int sCount = 0;
    int rCount = 0;
    int hCount = 0;
    int bCount = 0;
    int aCount = 0;
    int mCount = 0;
    int wCount = 0;

    for (final rawLine in raw.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('\$') || line.startsWith('#')) {
        continue;
      }
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 5) continue;

      final code = parts[0].toLowerCase();
      final x1 = double.tryParse(parts[1]) ?? 0;
      final y1 = double.tryParse(parts[2]) ?? 0;
      final x2 = double.tryParse(parts[3]) ?? 0;
      final y2 = double.tryParse(parts[4]) ?? 0;

      switch (code) {
        case 'v':
          vCount++;
          // CircuitJS1 format: v x1 y1 x2 y2 flags waveform freq maxVoltage ... [r=2.0]
          final voltage = parts.length > 8
              ? (double.tryParse(parts[8]) ?? 12.0)
              : 12.0;
          double internalR = 0.0;
          for (final tok in parts.skip(9)) {
            if (tok.startsWith('r=')) {
              internalR = math.max(0.0, double.tryParse(tok.substring(2)) ?? 0.0);
            }
          }
          elements.add(
            CircuitElement(
              id: 'V$vCount',
              type: CircuitComponentType.voltageSource,
              x1: x1,
              y1: y1,
              x2: x2,
              y2: y2,
              value: voltage,
              internalResistanceOhm: internalR,
            ),
          );
          break;

        case 's':
          sCount++;
          // CircuitJS1 format: s x1 y1 x2 y2 flags position momentary
          // position == 0 means closed, 1 means open
          final pos = parts.length > 6 ? (int.tryParse(parts[6]) ?? 0) : 0;
          elements.add(
            CircuitElement(
              id: 'S$sCount',
              type: CircuitComponentType.switchComp,
              x1: x1,
              y1: y1,
              x2: x2,
              y2: y2,
              isClosed: pos == 0,
            ),
          );
          break;

        case 'r':
          rCount++;
          final resistance = parts.length > 6
              ? (double.tryParse(parts[6]) ?? 100.0)
              : 100.0;
          elements.add(
            CircuitElement(
              id: 'R$rCount',
              type: CircuitComponentType.resistor,
              x1: x1,
              y1: y1,
              x2: x2,
              y2: y2,
              value: math.max(1.0, resistance),
            ),
          );
          break;

        case 'h':
          hCount++;
          // Rheostat format: h x1 y1 x2 y2 flags currentOhms [maxOhms]
          final currentOhms = parts.length > 6
              ? (double.tryParse(parts[6]) ?? 50.0)
              : 50.0;
          final maxOhms = parts.length > 7
              ? (double.tryParse(parts[7]) ?? math.max(100.0, currentOhms * 2))
              : math.max(100.0, currentOhms * 2);
          elements.add(
            CircuitElement(
              id: 'Rp$hCount',
              type: CircuitComponentType.rheostat,
              x1: x1,
              y1: y1,
              x2: x2,
              y2: y2,
              value: math.max(1.0, currentOhms),
              maxValue: math.max(currentOhms, maxOhms),
            ),
          );
          break;

        case 'b':
          bCount++;
          // Bulb format: b x1 y1 x2 y2 flags resistanceOhms [ratedPowerW]
          final resistance = parts.length > 6
              ? (double.tryParse(parts[6]) ?? 20.0)
              : 20.0;
          final ratedW = parts.length > 7
              ? (double.tryParse(parts[7]) ?? 2.0)
              : 2.0;
          elements.add(
            CircuitElement(
              id: 'L$bCount',
              type: CircuitComponentType.bulb,
              x1: x1,
              y1: y1,
              x2: x2,
              y2: y2,
              value: math.max(1.0, resistance),
              maxValue: math.max(0.1, ratedW),
            ),
          );
          break;

        case 'a':
          aCount++;
          elements.add(
            CircuitElement(
              id: 'A$aCount',
              type: CircuitComponentType.ammeter,
              x1: x1,
              y1: y1,
              x2: x2,
              y2: y2,
            ),
          );
          break;

        case 'm':
          mCount++;
          elements.add(
            CircuitElement(
              id: 'VM$mCount',
              type: CircuitComponentType.voltmeter,
              x1: x1,
              y1: y1,
              x2: x2,
              y2: y2,
            ),
          );
          break;

        case 'w':
          wCount++;
          elements.add(
            CircuitElement(
              id: 'W$wCount',
              type: CircuitComponentType.wire,
              x1: x1,
              y1: y1,
              x2: x2,
              y2: y2,
            ),
          );
          break;
      }
    }

    solveDc();
  }

  List<CircuitElement> get voltageSources => elements
      .where((e) => e.type == CircuitComponentType.voltageSource)
      .toList();

  List<CircuitElement> get resistors => elements
      .where(
        (e) =>
            e.type == CircuitComponentType.resistor ||
            e.type == CircuitComponentType.rheostat ||
            e.type == CircuitComponentType.bulb,
      )
      .toList();

  List<CircuitElement> get rheostats => elements
      .where((e) => e.type == CircuitComponentType.rheostat)
      .toList();

  List<CircuitElement> get bulbs =>
      elements.where((e) => e.type == CircuitComponentType.bulb).toList();

  List<CircuitElement> get ammeters =>
      elements.where((e) => e.type == CircuitComponentType.ammeter).toList();

  List<CircuitElement> get voltmeters =>
      elements.where((e) => e.type == CircuitComponentType.voltmeter).toList();

  List<CircuitElement> get switches =>
      elements.where((e) => e.type == CircuitComponentType.switchComp).toList();

  String toggleSwitch(String id) {
    final sw = elements.firstWhere((e) => e.id == id);
    sw.isClosed = !sw.isClosed;
    solveDc();
    return '将开关 ${sw.id} 切换为 ${sw.isClosed ? "闭合（通路）" : "断开（断路）"}';
  }

  String formatVoltageChange(String id, double oldVoltage, double newVoltage) {
    return '将电源 $id 电压从 ${oldVoltage.toStringAsFixed(1)}V 调整为 ${newVoltage.toStringAsFixed(1)}V';
  }

  String formatResistanceChange(String id, double oldOhms, double newOhms) {
    return '将电阻 $id 阻值从 ${oldOhms.toStringAsFixed(0)}Ω 调整为 ${newOhms.toStringAsFixed(0)}Ω';
  }

  String updateVoltage(String id, double newVoltage, {double? oldValueOverride}) {
    final src = elements.firstWhere((e) => e.id == id);
    final old = oldValueOverride ?? src.value;
    src.value = newVoltage;
    solveDc();
    return formatVoltageChange(src.id, old, newVoltage);
  }

  String updateResistance(String id, double newOhms, {double? oldValueOverride}) {
    final res = elements.firstWhere((e) => e.id == id);
    final old = oldValueOverride ?? res.value;
    res.value = math.max(1.0, newOhms);
    solveDc();
    return formatResistanceChange(res.id, old, newOhms);
  }

  void step(double dt) {
    if (!isRunning) return;
    final clamped = dt.clamp(0.0, 0.05);
    elapsedTime += clamped;
    // Animate current flow speed proportional to total current
    final speed = (totalCurrentA * 8.0).clamp(0.0, 4.5);
    electronPhase = (electronPhase + clamped * speed) % 1.0;

    if (currentHistory.isEmpty || elapsedTime - currentHistory.last.time >= 0.08) {
      currentHistory.add(TelemetryPoint(elapsedTime, totalCurrentA * 1000.0)); // mA
      if (currentHistory.length > 100) {
        currentHistory.removeAt(0);
      }
    }
  }

  /// Solves the circuit using Modified Nodal Analysis (MNA).
  /// Wires and closed switches are modeled as tiny resistances (1e-4 Ω) so every
  /// element gets an exact branch current for animation!
  void solveDc() {
    for (final e in elements) {
      e.currentA = 0.0;
      e.voltageDropV = 0.0;
      e.powerW = 0.0;
    }

    if (elements.isEmpty) return;

    // Assign integer node IDs to distinct (x, y) coordinates
    final pointToNode = <String, int>{};
    int getNode(double x, double y) {
      final key = '${x.round()},${y.round()}';
      return pointToNode.putIfAbsent(key, () => pointToNode.length);
    }

    for (final e in elements) {
      getNode(e.x1, e.y1);
      getNode(e.x2, e.y2);
    }

    final sources = voltageSources;
    if (sources.isEmpty) {
      totalVoltageV = 0;
      totalCurrentA = 0;
      totalPowerW = 0;
      equivalentResistanceOhm = double.infinity;
      return;
    }

    // Ground reference = negative terminal (x1, y1) of first voltage source
    final groundNode = getNode(sources.first.x1, sources.first.y1);
    final nodeCount = pointToNode.length;

    // Map non-ground nodes to matrix indices 0 .. n-1
    final nodeToRow = <int, int>{};
    int nextRow = 0;
    for (var n = 0; n < nodeCount; n++) {
      if (n != groundNode) {
        nodeToRow[n] = nextRow++;
      }
    }

    final n = nextRow;
    final m = sources.length;
    final dim = n + m;
    final a = List.generate(dim, (_) => List<double>.filled(dim, 0.0));
    final b = List<double>.filled(dim, 0.0);

    // Stamp tiny conductance to ground on all nodes to avoid singular matrices when switch is open
    for (var i = 0; i < n; i++) {
      a[i][i] += 1e-11;
    }

    void stampConductance(int n1, int n2, double g) {
      final r1 = nodeToRow[n1];
      final r2 = nodeToRow[n2];
      if (r1 != null) a[r1][r1] += g;
      if (r2 != null) a[r2][r2] += g;
      if (r1 != null && r2 != null) {
        a[r1][r2] -= g;
        a[r2][r1] -= g;
      }
    }

    for (final e in elements) {
      final n1 = getNode(e.x1, e.y1);
      final n2 = getNode(e.x2, e.y2);
      switch (e.type) {
        case CircuitComponentType.resistor:
        case CircuitComponentType.rheostat:
        case CircuitComponentType.bulb:
          stampConductance(n1, n2, 1.0 / math.max(1e-3, e.value));
          break;
        case CircuitComponentType.wire:
          stampConductance(n1, n2, 1.0 / 1e-4);
          break;
        case CircuitComponentType.ammeter:
          stampConductance(n1, n2, 1.0 / 1e-3);
          break;
        case CircuitComponentType.voltmeter:
          stampConductance(n1, n2, 1.0 / 1e7);
          break;
        case CircuitComponentType.switchComp:
          stampConductance(n1, n2, e.isClosed ? (1.0 / 1e-4) : 1e-11);
          break;
        case CircuitComponentType.voltageSource:
          break;
      }
    }

    // Stamp voltage sources: V(pos = p2) - V(neg = p1) - r * x[row] = E
    for (var k = 0; k < m; k++) {
      final src = sources[k];
      final nNeg = getNode(src.x1, src.y1);
      final nPos = getNode(src.x2, src.y2);
      final rNeg = nodeToRow[nNeg];
      final rPos = nodeToRow[nPos];
      final row = n + k;

      if (rPos != null) {
        a[rPos][row] += 1.0;
        a[row][rPos] += 1.0;
      }
      if (rNeg != null) {
        a[rNeg][row] -= 1.0;
        a[row][rNeg] -= 1.0;
      }
      if (src.internalResistanceOhm > 0) {
        a[row][row] -= src.internalResistanceOhm;
      }
      b[row] = src.value;
    }

    final x = _solveLinearSystem(a, b);
    if (x == null) return;

    double voltageOf(int node) {
      final r = nodeToRow[node];
      return r == null ? 0.0 : x[r];
    }

    for (var k = 0; k < m; k++) {
      final src = sources[k];
      // MNA current enters positive terminal -> conventional outgoing current from neg->pos is -x[n+k]
      final current = -x[n + k];
      src.currentA = current.abs() < 1e-7 ? 0.0 : current;
      final terminalV =
          voltageOf(getNode(src.x2, src.y2)) - voltageOf(getNode(src.x1, src.y1));
      src.voltageDropV = terminalV.abs() < 1e-6 ? 0.0 : terminalV;
      src.powerW = (src.value * src.currentA).abs();
    }

    for (final e in elements) {
      if (e.type == CircuitComponentType.voltageSource) continue;
      final v1 = voltageOf(getNode(e.x1, e.y1));
      final v2 = voltageOf(getNode(e.x2, e.y2));
      final dv = v1 - v2;
      e.voltageDropV = dv.abs() < 1e-6 ? 0.0 : dv;

      double resistance;
      switch (e.type) {
        case CircuitComponentType.resistor:
        case CircuitComponentType.rheostat:
        case CircuitComponentType.bulb:
          resistance = math.max(1e-3, e.value);
          break;
        case CircuitComponentType.wire:
          resistance = 1e-4;
          break;
        case CircuitComponentType.ammeter:
          resistance = 1e-3;
          break;
        case CircuitComponentType.voltmeter:
          resistance = 1e7;
          break;
        case CircuitComponentType.switchComp:
          resistance = e.isClosed ? 1e-4 : 1e11;
          break;
        case CircuitComponentType.voltageSource:
          resistance = 1e-4;
          break;
      }
      final i = dv / resistance;
      e.currentA = i.abs() < 1e-6 ? 0.0 : i;
      e.powerW = (e.voltageDropV * e.currentA).abs();
    }

    totalVoltageV = sources.first.voltageDropV;
    totalCurrentA = sources.first.currentA.abs();
    totalPowerW = sources.first.value * totalCurrentA;
    equivalentResistanceOhm =
        totalCurrentA > 1e-6 ? (sources.first.value / totalCurrentA) : double.infinity;
  }

  List<double>? _solveLinearSystem(List<List<double>> a, List<double> b) {
    final n = b.length;
    if (n == 0) return [];
    final mat = List.generate(n, (i) => [...a[i], b[i]]);

    for (var col = 0; col < n; col++) {
      var pivot = col;
      var maxVal = mat[col][col].abs();
      for (var row = col + 1; row < n; row++) {
        final v = mat[row][col].abs();
        if (v > maxVal) {
          maxVal = v;
          pivot = row;
        }
      }
      if (maxVal < 1e-14) return null;

      if (pivot != col) {
        final tmp = mat[col];
        mat[col] = mat[pivot];
        mat[pivot] = tmp;
      }

      final div = mat[col][col];
      for (var j = col; j <= n; j++) {
        mat[col][j] /= div;
      }

      for (var row = 0; row < n; row++) {
        if (row == col) continue;
        final factor = mat[row][col];
        if (factor == 0) continue;
        for (var j = col; j <= n; j++) {
          mat[row][j] -= factor * mat[col][j];
        }
      }
    }

    return List<double>.generate(n, (i) => mat[i][n]);
  }

  Map<String, dynamic> buildTelemetry() {
    final allSwitchesClosed = switches.isEmpty || switches.every((s) => s.isClosed);
    return {
      'total_voltage_v': double.parse(totalVoltageV.toStringAsFixed(2)),
      'total_current_a': double.parse(totalCurrentA.toStringAsFixed(4)),
      'total_current_ma': double.parse((totalCurrentA * 1000).toStringAsFixed(1)),
      'total_power_w': double.parse(totalPowerW.toStringAsFixed(3)),
      'equivalent_resistance_ohm': equivalentResistanceOhm.isFinite
          ? double.parse(equivalentResistanceOhm.toStringAsFixed(1))
          : '∞',
      'switch_closed': allSwitchesClosed,
      'resistors': {
        for (final r in resistors)
          r.id: {
            'ohms': r.value,
            'voltage_v': double.parse(r.voltageDropV.abs().toStringAsFixed(2)),
            'current_ma': double.parse((r.currentA.abs() * 1000).toStringAsFixed(1)),
            'power_w': double.parse(r.powerW.toStringAsFixed(3)),
          },
      },
    };
  }
}
