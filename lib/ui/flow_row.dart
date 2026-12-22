import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../api/definitions.dart';
import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import 'components.dart';
import 'theme.dart';

/// Look of a mood: a color and a sign.
class _Mood {
  final Color color;
  final Color sign;
  final IconData icon;
  const _Mood(this.color, this.sign, this.icon);

  static const _Mood _flow =
      _Mood(Color(0xFF3BB2F6), Color(0xFF0C1030), LineIcons.flow);

  /// By what their identifier, or their name, contains
  static const Map<String, _Mood> _known = {
    'motivation': _Mood(Color(0xFFFFC44D), Color(0xFF3A2500), LineIcons.bolt),
    'vibe': _Mood(Color(0xFFFF9F7C), Color(0xFF4E1A0B), LineIcons.sun),
    'chill': _Mood(Color(0xFF7BD389), Color(0xFF0F3A1D), LineIcons.waves),
    'party': _Mood(Color(0xFFFF8AA8), Color(0xFF4B0E22), LineIcons.burst),
    'focus': _Mood(Color(0xFFB9A5F5), Color(0xFF241552), LineIcons.target),
    'melanchol': _Mood(Color(0xFF8FB3FF), Color(0xFF10265C), LineIcons.drop),
    'you_and_me': _Mood(Color(0xFFF2A0D8), Color(0xFF4A0F3A), LineIcons.heart),
  };

  /// Flows made around a genre
  static const List<_Mood> _others = [
    _Mood(Color(0xFF6FD6D2), Color(0xFF0B3A3C), LineIcons.double_note),
    _Mood(Color(0xFFE3A4EC), Color(0xFF3E1147), LineIcons.radio),
    _Mood(Color(0xFFC6DE7A), Color(0xFF2A3A08), LineIcons.note_wave),
    _Mood(Color(0xFFFFD68A), Color(0xFF402A00), LineIcons.audio_setting),
  ];

  static List<_Mood> of(List<DeezerFlow> flows) {
    int next = 0;
    return [
      for (int i = 0; i < flows.length; i++)
        if (i == 0)
          _flow
        else
          _find('${flows[i].id} ${flows[i].title}'.toLowerCase()) ??
              _others[next++ % _others.length],
    ];
  }

  static _Mood? _find(String name) {
    for (final MapEntry(key: word, value: mood) in _known.entries) {
      if (name.contains(word)) return mood;
    }
    return null;
  }
}

/// Flow, one bubble per mood.
class FlowRow extends StatefulWidget {
  final List<DeezerFlow> flows;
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

  void _play(int index) {
    final DeezerFlow flow = widget.flows[index];
    setState(() => _picked = index);
    _player.playFromSmartTrackList(
        SmartTrackList(id: 'flow', title: flow.title, flowType: flow.id));
  }

  late List<_Mood> _moods = _Mood.of(widget.flows);

  @override
  void didUpdateWidget(FlowRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _moods = _Mood.of(widget.flows);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        height: FlowRow.heightOf(context),
        child: StreamBuilder<MediaItem?>(
          stream: _player.mediaItem,
          builder: (context, _) {
            final int selected = _selected;
            return ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: pageMargin - 8),
              itemCount: widget.flows.length,
              itemBuilder: (context, i) => _Bubble(
                flow: widget.flows[i],
                mood: _moods[i],
                isSelected: i == selected,
                onTap: () => _play(i),
              ),
            );
          },
        ),
      );
}

class _Bubble extends StatelessWidget {
  static const double size = 88;

  final DeezerFlow flow;
  final _Mood mood;
  final bool isSelected;
  final VoidCallback onTap;
  const _Bubble({
    required this.flow,
    required this.mood,
    required this.isSelected,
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
                  child: Icon(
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
