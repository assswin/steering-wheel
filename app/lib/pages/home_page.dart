import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:steering_wheel_sim/repository/home_repository.dart';

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key});

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  static const platformEventChannel = EventChannel('sensorData');
  static const vibrateChannel = MethodChannel('vibrateChannel');
  late final HomeRepository _repository;
  final TextEditingController _ctrlIp = TextEditingController();
  final TextEditingController _ctrlPort = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  final Set<int> _brakePointers = {};
  final Set<int> _throttlePointers = {};
  final Set<int> _nitroPointers = {};
  final Set<int> _handbrakePointers = {};

  double rawSteerAngle = 0.0;
  double _lastAccelAngle = 0.0;
  double centerOffset = 0.0;
  bool _isUpright = false;
  int _flatStillMs = 0;
  int lastTimestamp = 0;
  int _lastRumbleMs = 0;
  bool _isRumbling = false;
  String ip = "";
  String port = "";
  StreamSubscription? _sensorSub;

  double get steerAngle => (rawSteerAngle - centerOffset).clamp(-90.0, 90.0);
  int get throttle => _throttlePointers.isNotEmpty ? 1 : 0;
  int get brake => _brakePointers.isNotEmpty ? 1 : 0;
  int get nitro => _nitroPointers.isNotEmpty ? 1 : 0;
  int get handbrake => _handbrakePointers.isNotEmpty ? 1 : 0;
  bool get isConfigured => ip.isNotEmpty && port.isNotEmpty;

  void _sendState() {
    if (!isConfigured) return;
    _repository.sendUdpMessage(
      "angle:${steerAngle.toStringAsFixed(2)}|throttle:$throttle|brake:$brake|nitro:$nitro|handbrake:$handbrake",
      ip,
      port,
    );
  }

  Future<void> _loadSavedConnection() async {
    final prefs = await SharedPreferences.getInstance();
    final savedIp = prefs.getString('udp_ip') ?? "";
    final savedPort = prefs.getString('udp_port') ?? "";
    if (!mounted) return;
    setState(() {
      ip = savedIp;
      port = savedPort;
      _ctrlIp.text = savedIp;
      _ctrlPort.text = savedPort;
    });
  }

  void _handleRumble(int large, int small) {
    final intensity = max(large, small).clamp(0, 255);
    final now = DateTime.now().millisecondsSinceEpoch;
    if (intensity <= 10) {
      if (_isRumbling) {
        _isRumbling = false;
        vibrateChannel.invokeMethod('stop');
      }
      return;
    }
    if (now - _lastRumbleMs >= 120) {
      _lastRumbleMs = now;
      _isRumbling = true;
      vibrateChannel.invokeMethod('vibrate', {
        'duration': 180,
        'amplitude': intensity,
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _repository = HomeRepository(onRumble: _handleRumble);
    _loadSavedConnection();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sensorSub = platformEventChannel.receiveBroadcastStream().listen((data) {
        final now = DateTime.now().millisecondsSinceEpoch;
        if (lastTimestamp == 0) {
          lastTimestamp = now;
          return;
        }
        final deltaTime = ((now - lastTimestamp) / 1000.0).clamp(0.0, 0.1);
        lastTimestamp = now;

        final gyro = data['gyroscope'];
        if (gyro == null) return;
        final gx = double.parse("${gyro['x']}").toDouble();
        final gy = double.parse("${gyro['y']}").toDouble();
        double rotationZ = double.parse("${gyro['z']}").toDouble();
        final totalGyro = gx.abs() + gy.abs() + rotationZ.abs();
        if (rotationZ.abs() < 0.035) {
          rotationZ = 0.0;
        }

        // In Android device coordinates, +Z rotation is counter-clockwise (left),
        // so negate it so positive steerAngle = clockwise (right).
        final gyroDelta = -rotationZ * deltaTime * (180 / pi);
        var nextAngle = rawSteerAngle + gyroDelta;

        final accel = data['accelerometer'];
        if (accel != null) {
          final ax = double.parse("${accel['x']}").toDouble();
          final ay = double.parse("${accel['y']}").toDouble();
          final xyMag = sqrt(ax * ax + ay * ay);

          final rot = (data['rotation'] as int?) ?? 1;
          double gravLeft;
          double gravUp;
          switch (rot) {
            case 0: // Portrait
              gravLeft = -ax;
              gravUp = ay;
              break;
            case 1: // Landscape-left
              gravLeft = ay;
              gravUp = ax;
              break;
            case 2: // Reverse portrait
              gravLeft = ax;
              gravUp = -ay;
              break;
            case 3: // Landscape-right
              gravLeft = -ay;
              gravUp = -ax;
              break;
            default:
              gravLeft = ay;
              gravUp = ax;
          }

          // Require >= ~23 deg pitch above horizontal (xyMag > 3.8) so near-flat desks/laps
          // cannot blow up atan2(gravLeft, ~0) into 35..85 deg when motionless.
          _isUpright = xyMag > 3.8;
          if (_isUpright) {
            _flatStillMs = 0;
            if (gravUp > 2.0) {
              final accelAngle = (atan2(gravLeft, gravUp) * (180 / pi)).clamp(-90.0, 90.0);
              _lastAccelAngle = accelAngle;
              nextAngle = 0.95 * nextAngle + 0.05 * accelAngle;
            }
          } else {
            // When resting flat/horizontal and motionless, smoothly auto-zero stuck gyro angle
            // and clear any stale center offset instead of freezing at ~35 deg.
            if (totalGyro < 0.08) {
              _flatStillMs += (deltaTime * 1000).round();
              if (_flatStillMs >= 400) {
                nextAngle *= 0.88;
                centerOffset *= 0.88;
                if (nextAngle.abs() < 0.15) nextAngle = 0.0;
                if (centerOffset.abs() < 0.15) centerOffset = 0.0;
              }
            } else {
              _flatStillMs = 0;
            }
          }
        }

        rawSteerAngle = nextAngle.clamp(-90.0, 90.0);

        if (mounted) {
          setState(() {});
        }
        _sendState();
      });
    });
  }

  @override
  void dispose() {
    _sensorSub?.cancel();
    _ctrlIp.dispose();
    _ctrlPort.dispose();
    _repository.closeUdp();
    super.dispose();
  }

  void _openConnectionDialog() {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return Form(
          key: _formKey,
          child: Center(
            child: SingleChildScrollView(
              child: Dialog(
                backgroundColor: const Color(0xFF171C28),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 14.0,
                    children: [
                      const Text(
                        "Connection Settings",
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      TextFormField(
                        controller: _ctrlIp,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.computer),
                          hintText: "10.152.136.190",
                          labelText: "PC IPv4 Address",
                          border: OutlineInputBorder(),
                        ),
                        validator: (value) =>
                            (value ?? "").trim().isEmpty ? "Required" : null,
                      ),
                      TextFormField(
                        controller: _ctrlPort,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.lan),
                          hintText: "3333",
                          labelText: "UDP Port",
                          border: OutlineInputBorder(),
                        ),
                        validator: (value) =>
                            (value ?? "").trim().isEmpty ? "Required" : null,
                      ),
                      FilledButton.icon(
                        onPressed: () async {
                          if (!_formKey.currentState!.validate()) return;
                          final newIp = _ctrlIp.text.trim();
                          final newPort = _ctrlPort.text.trim();
                          final prefs = await SharedPreferences.getInstance();
                          await prefs.setString('udp_ip', newIp);
                          await prefs.setString('udp_port', newPort);
                          if (!mounted || !dialogContext.mounted) return;
                          setState(() {
                            ip = newIp;
                            port = newPort;
                          });
                          Navigator.pop(dialogContext);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text("Connected to $newIp:$newPort")),
                          );
                        },
                        icon: const Icon(Icons.check),
                        label: const Text("Save & Connect"),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildControlButton({
    required String label,
    required IconData icon,
    required Color activeColor,
    required bool isActive,
    required Set<int> pointers,
    double iconSize = 38,
    double fontSize = 15,
    EdgeInsets margin = const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
  }) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        setState(() => pointers.add(e.pointer));
        HapticFeedback.lightImpact();
        _sendState();
      },
      onPointerUp: (e) {
        setState(() => pointers.remove(e.pointer));
        _sendState();
      },
      onPointerCancel: (e) {
        setState(() => pointers.remove(e.pointer));
        _sendState();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 50),
        margin: margin,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isActive
                ? [activeColor.withValues(alpha: 0.9), activeColor.withValues(alpha: 0.55)]
                : [const Color(0xFF1D2433), const Color(0xFF141923)],
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: isActive ? activeColor : const Color(0xFF2D374B),
            width: isActive ? 2.5 : 1.5,
          ),
          boxShadow: isActive
              ? [
                  BoxShadow(
                    color: activeColor.withValues(alpha: 0.45),
                    blurRadius: 20,
                    spreadRadius: 1,
                  )
                ]
              : [],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: iconSize,
              color: isActive ? Colors.white : Colors.white70,
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
                color: isActive ? Colors.white : Colors.white70,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentAngle = steerAngle;
    final norm = (currentAngle / 28.0).clamp(-1.0, 1.0);

    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            // Left column: Handbrake (top) + Brake pedal (bottom)
            SizedBox(
              width: 155,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 2,
                    child: _buildControlButton(
                      label: "HANDBRAKE",
                      icon: Icons.lock_rounded,
                      activeColor: const Color(0xFFF59E0B),
                      isActive: handbrake == 1,
                      pointers: _handbrakePointers,
                      iconSize: 28,
                      fontSize: 13,
                      margin: const EdgeInsets.fromLTRB(10, 10, 10, 5),
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: _buildControlButton(
                      label: "BRAKE",
                      icon: Icons.pan_tool_rounded,
                      activeColor: const Color(0xFFEF4444),
                      isActive: brake == 1,
                      pointers: _brakePointers,
                      margin: const EdgeInsets.fromLTRB(10, 5, 10, 10),
                    ),
                  ),
                ],
              ),
            ),

            // Center: Racing Cockpit HUD + Visual Wheel + Re-center
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Top connection pill
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: InkWell(
                      onTap: _openConnectionDialog,
                      borderRadius: BorderRadius.circular(30),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF171C28),
                          borderRadius: BorderRadius.circular(30),
                          border: Border.all(
                            color: isConfigured
                                ? const Color(0xFF22C55E).withValues(alpha: 0.6)
                                : const Color(0xFFF59E0B).withValues(alpha: 0.7),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.circle,
                              size: 10,
                              color: isConfigured
                                  ? const Color(0xFF22C55E)
                                  : const Color(0xFFF59E0B),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              isConfigured
                                  ? "$ip:$port"
                                  : "Tap to set IP & Port",
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Icon(Icons.settings, size: 16),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // Center rotating wheel + steering angle bar
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Transform.rotate(
                        angle: currentAngle * (pi / 180.0),
                        child: Container(
                          width: 112,
                          height: 112,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: const Color(0xFF3B82F6),
                              width: 8,
                            ),
                            color: const Color(0xFF151B26),
                          ),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Container(
                                width: 88,
                                height: 10,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF2A3447),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                              Positioned(
                                top: 2,
                                child: Container(
                                  width: 10,
                                  height: 16,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEF4444),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                              Container(
                                width: 28,
                                height: 28,
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Color(0xFF3B82F6),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        "${currentAngle >= 0 ? '+' : ''}${currentAngle.toStringAsFixed(1)}°",
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 6),
                      SizedBox(
                        width: 220,
                        height: 8,
                        child: CustomPaint(
                          painter: _SteerBarPainter(norm),
                        ),
                      ),
                    ],
                  ),

                  // Bottom: Re-center button
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: OutlinedButton.icon(
                      onPressed: () {
                        setState(() {
                          if (_isUpright && rawSteerAngle.abs() <= 10.0) {
                            centerOffset = rawSteerAngle;
                          } else {
                            rawSteerAngle = _isUpright ? _lastAccelAngle : 0.0;
                            centerOffset = 0.0;
                          }
                        });
                        _sendState();
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Color(0xFF334155)),
                        backgroundColor: const Color(0xFF171C28),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.my_location_rounded, size: 18),
                      label: const Text(
                        "RE-CENTER (0°)",
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Right column: Nitro (top) + Throttle pedal (bottom)
            SizedBox(
              width: 155,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 2,
                    child: _buildControlButton(
                      label: "NITRO",
                      icon: Icons.bolt_rounded,
                      activeColor: const Color(0xFF06B6D4),
                      isActive: nitro == 1,
                      pointers: _nitroPointers,
                      iconSize: 32,
                      fontSize: 14,
                      margin: const EdgeInsets.fromLTRB(10, 10, 10, 5),
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: _buildControlButton(
                      label: "THROTTLE",
                      icon: Icons.speed_rounded,
                      activeColor: const Color(0xFF22C55E),
                      isActive: throttle == 1,
                      pointers: _throttlePointers,
                      margin: const EdgeInsets.fromLTRB(10, 5, 10, 10),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SteerBarPainter extends CustomPainter {
  final double norm;
  _SteerBarPainter(this.norm);

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()
      ..color = const Color(0xFF1E2636)
      ..style = PaintingStyle.fill;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(4)),
      bgPaint,
    );

    final midX = size.width / 2;
    final fillPaint = Paint()
      ..color = const Color(0xFF3B82F6)
      ..style = PaintingStyle.fill;
    final targetX = midX + (norm * midX);
    final left = min(midX, targetX);
    final right = max(midX, targetX);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(left, 0, right, size.height),
        const Radius.circular(4),
      ),
      fillPaint,
    );

    final centerPaint = Paint()
      ..color = Colors.white54
      ..strokeWidth = 2;
    canvas.drawLine(Offset(midX, 0), Offset(midX, size.height), centerPaint);
  }

  @override
  bool shouldRepaint(covariant _SteerBarPainter oldDelegate) =>
      oldDelegate.norm != norm;
}
