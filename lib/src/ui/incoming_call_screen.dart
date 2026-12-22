// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'view360_call_theme.dart';
import '../manager/view360_call_manager.dart';
import '../models/incoming_call_event.dart';

/// Screen displayed when an incoming voice call is received while the app is in the foreground.
class View360IncomingCallScreen extends StatefulWidget {
  final View360CallManager manager;
  final IncomingCallEvent event;

  const View360IncomingCallScreen({
    super.key,
    required this.manager,
    required this.event,
  });

  @override
  State<View360IncomingCallScreen> createState() => _IncomingCallScreenState();
}

class _IncomingCallScreenState extends State<View360IncomingCallScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;
  bool _isActionProcessing = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 0.95, end: 1.1).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _handleAccept() async {
    if (_isActionProcessing) return;
    setState(() {
      _isActionProcessing = true;
    });

    final res = await widget.manager.acceptCall(widget.event);
    if (mounted && !res.success) {
      setState(() {
        _isActionProcessing = false;
      });
    }
  }

  Future<void> _handleReject() async {
    if (_isActionProcessing) return;
    setState(() {
      _isActionProcessing = true;
    });

    final res = await widget.manager.rejectCall(widget.event);
    if (mounted && !res.success) {
      setState(() {
        _isActionProcessing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final callerDisplayName =
        widget.event.callerName ?? widget.event.callerId;
    final mediaQuery = MediaQuery.of(context);
    final screenHeight = mediaQuery.size.height;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleReject();
        }
      },
      child: Scaffold(
        backgroundColor: View360CallTheme.of(context).incomingBackground,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // Top Header
                Column(
                  children: [
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.12),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: View360CallTheme.of(context).accept,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Incoming Voice Call',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: View360CallTheme.of(context).textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      callerDisplayName,
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        letterSpacing: -0.5,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'View360 Voice Call',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w400,
                        color: View360CallTheme.of(context).textSecondary,
                      ),
                    ),
                  ],
                ),

                // Center Pulsing Avatar
                ScaleTransition(
                  scale: _pulseAnimation,
                  child: Container(
                    width: 140,
                    height: 140,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: View360CallTheme.of(context).surface,
                      border: Border.all(
                        color: View360CallTheme.of(context).accent.withValues(alpha: 0.4),
                        width: 3,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: View360CallTheme.of(context).accent.withValues(alpha: 0.25),
                          blurRadius: 36,
                          spreadRadius: 8,
                        ),
                      ],
                    ),
                    child: Center(
                      child: Text(
                        callerDisplayName.isNotEmpty
                            ? callerDisplayName[0].toUpperCase()
                            : '?',
                        style: TextStyle(
                          fontSize: 48,
                          fontWeight: FontWeight.w700,
                          color: View360CallTheme.of(context).accent,
                        ),
                      ),
                    ),
                  ),
                ),

                // Bottom Action Buttons (Decline / Accept)
                Padding(
                  padding: EdgeInsets.only(bottom: screenHeight * 0.04),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      // Decline Button
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InkWell(
                            onTap: _isActionProcessing ? null : _handleReject,
                            borderRadius: BorderRadius.circular(40),
                            child: Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: View360CallTheme.of(context).danger,
                                boxShadow: [
                                  BoxShadow(
                                    color: View360CallTheme.of(context).danger.withValues(
                                      alpha: 0.35,
                                    ),
                                    blurRadius: 20,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: const Icon(
                                Icons.call_end_rounded,
                                color: Colors.white,
                                size: 32,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Decline',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: View360CallTheme.of(context).textSecondary,
                            ),
                          ),
                        ],
                      ),

                      // Accept Button
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InkWell(
                            onTap: _isActionProcessing ? null : _handleAccept,
                            borderRadius: BorderRadius.circular(40),
                            child: Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: View360CallTheme.of(context).accept,
                                boxShadow: [
                                  BoxShadow(
                                    color: View360CallTheme.of(context).accept.withValues(
                                      alpha: 0.35,
                                    ),
                                    blurRadius: 20,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: const Icon(
                                Icons.call_rounded,
                                color: Colors.white,
                                size: 32,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Accept',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: View360CallTheme.of(context).textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
