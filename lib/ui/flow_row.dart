import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:rxdart/rxdart.dart';

import '../api/definitions.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import 'components.dart';
import 'theme.dart';
import 'tiles.dart';

/// Look of a mood: a color and a sign.
class _Mood {
  final Color color;
  final Color sign;
  final IconData icon;
  const _Mood(this.color, this.sign, this.icon);

  static const _Mood _flow =
      _Mood(Color(0xFF3BB2F6), Color(0xFF0C1030), LineIcons.flow);

  /// By their name on YouTube, see `Catalog`
  static const Map<String, _Mood> _known = {
    'chill': _Mood(Color(0xFF7BD389), Color(0xFF0F3A1D), LineIcons.waves),
    'energize': _Mood(Color(0xFFFFC44D), Color(0xFF3A2500), LineIcons.bolt),
    'feel good': _Mood(Color(0xFFFF9F7C), Color(0xFF4E1A0B), LineIcons.sun),
    'party': _Mood(Color(0xFFFF8AA8), Color(0xFF4B0E22), LineIcons.burst),
    'focus': _Mood(Color(0xFFB9A5F5), Color(0xFF241552), LineIcons.target),
    'romance': _Mood(Color(0xFFF2A0D8), Color(0xFF4A0F3A), LineIcons.heart),
    'sad': _Mood(Color(0xFF8FB3FF), Color(0xFF10265C), LineIcons.drop),
    'workout': _Mood(Color(0xFFC6DE7A), Color(0xFF2A3A08), LineIcons.rocket),
    'sleep': _Mood(Color(0xFF8E9BE8), Color(0xFF151C52), LineIcons.moon),
    'commute': _Mood(Color(0xFF6FD6D2), Color(0xFF0B3A3C), LineIcons.compass),
    'gaming': _Mood(Color(0xFFE3A4EC), Color(0xFF3E1147), LineIcons.sparkles),
  };

  static _Mood of(FlowMood flow) => _known[flow.id] ?? _flow;
}

/// Flow, one bubble per mood.
class FlowRow extends StatefulWidget {
  final List<FlowMood> flows;
  const FlowRow(this.flows, {super.key});

  static double heightOf(BuildContext context) =>
      _Bubble.size + 24 + MediaQuery.textScalerOf(context).scale(20);

  @override
  State<FlowRow> createState() => _FlowRowState();
}

class _FlowRowState extends State<FlowRow> {
  final AudioPlayerHandler _player = GetIt.I<AudioPlayerHandler>();
  int _picked = 0;

  /// The one playing, or the last one chosen
  int get _selected {
    if (_player.queueSource?.source != 'flow') return _picked;
    final String? title = _player.queueSource?.text;
    final int index = widget.flows.indexWhere((f) => f.title == title);
    return index < 0 ? _picked : index;
  }

  static Mix _mixOf(FlowMood flow) =>
      Mix(id: 'flow', title: flow.title, flowType: flow.target);

  late final Stream<Object?> _changes =
      Rx.merge<Object?>([_player.mediaItem, _player.starting]);

  void _play(int index) {
    setState(() => _picked = index);
    _player.playFromMix(_mixOf(widget.flows[index]));
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        height: FlowRow.heightOf(context),
        child: StreamBuilder<Object?>(
          stream: _changes,
          builder: (context, _) {
            final int selected = _selected;
            final Set<String> starting = _player.starting.value;
            return ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: pageMargin - 8),
              itemCount: widget.flows.length,
              itemBuilder: (context, i) => _Bubble(
                flow: widget.flows[i],
                mood: _Mood.of(widget.flows[i]),
                isSelected: i == selected,
                isStarting: starting
                    .contains(AudioPlayerHandler.keyOf(_mixOf(widget.flows[i]))),
                onTap: () => _play(i),
              ),
            );
          },
        ),
      );
}

class _Bubble extends StatelessWidget {
  static const double size = 88;

  final FlowMood flow;
  final _Mood mood;
  final bool isSelected;

  /// Asked for, and not heard yet
  final bool isStarting;
  final VoidCallback onTap;
  const _Bubble({
    required this.flow,
    required this.mood,
    required this.isSelected,
    required this.isStarting,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: isSelected,
        label: flow.title,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Column(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    color: mood.color,
                    shape: BoxShape.circle,
                    boxShadow: [
                      // Ring, drawn from the outside in
                      BoxShadow(
                        color: isSelected ? mood.color : Colors.transparent,
                        spreadRadius: isSelected ? 5 : 0,
                      ),
                      BoxShadow(
                        color: AlchemyPalette.of(context)
                            .background
                            .withValues(alpha: isSelected ? 1 : 0),
                        spreadRadius: isSelected ? 3 : 0,
                      ),
                    ],
                  ),
                  child: isStarting
                      ? Center(child: WaitingRing(size: 32, color: mood.sign))
                      : Icon(
                          mood.icon,
                          size: 34,
                          color: mood.sign,
                        ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  width: size,
                  child: Text(
                    flow.title ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.2,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
