import 'package:material_ui/material_ui.dart';

import 'study_os_svg_icons.dart';

/// Own drawing for a day without classes: the same on every system.
class PartyFace extends StatelessWidget {
  final double size;
  const PartyFace({super.key, this.size = 124});

  @override
  Widget build(BuildContext context) =>
      ExcludeSemantics(child: StudyOsSvgIcons.icon(_svg, size: size));

  static const String _svg =
      '<svg width="120" height="120" viewBox="4 10 112 112"><defs><radialGradient id="pf" cx="50%" cy="24%" r="80%"><stop offset="0" stop-color="#FFF39A"/>'
      '<stop offset=".3" stop-color="#FFDC45"/><stop offset=".72" stop-color="#FDB92B"/><stop offset="1" stop-color="#EE8A17"/></radialGradient>'
      '<radialGradient id="pk"><stop offset="0" stop-color="#FF6A2B" stop-opacity=".62"/><stop offset="1" stop-color="#FF7A2B" stop-opacity="0"/>'
      '</radialGradient><linearGradient id="ph" x1="0" y1="0" x2="1" y2=".6"><stop offset="0" stop-color="#2436B8"/><stop offset=".55" stop-color="#4A5CF0"/>'
      '<stop offset="1" stop-color="#2B3AC4"/></linearGradient><clipPath id="pc"><path d="M10.5 19Q11 17 13 18L42 27Q27 34 19.5 50Z"/></clipPath></defs>'
      '<rect x="46.5" y="19.9" width="6" height="5.2" rx="0.8" fill="#F9A23B" transform="rotate(20 49.5 22.5)"/>'
      '<rect x="92" y="22.4" width="6" height="5.2" rx="0.8" fill="#3A6FE0" transform="rotate(25 95 25)"/>'
      '<rect x="100" y="45.4" width="6" height="5.2" rx="0.8" fill="#FFE047" transform="rotate(5 103 48)"/>'
      '<rect x="15" y="84.4" width="6" height="5.2" rx="0.8" fill="#3A6FE0" transform="rotate(-35 18 87)"/>'
      '<rect x="17" y="105.4" width="6" height="5.2" rx="0.8" fill="#E8455F" transform="rotate(40 20 108)"/>'
      '<rect x="95" y="100.4" width="6" height="5.2" rx="0.8" fill="#F9A23B" transform="rotate(10 98 103)"/>'
      '<circle cx="60" cy="68" r="45.5" fill="url(#pf)"/><circle cx="30" cy="76" r="15" fill="url(#pk)"/><circle cx="90" cy="76" r="15" fill="url(#pk)"/>'
      '<path d="M10.5 19Q11 17 13 18L42 27Q27 34 19.5 50Z" fill="url(#ph)"/><g clip-path="url(#pc)" stroke="#F45CC0" stroke-width="4.2" fill="none">'
      '<path d="M8 29Q17 25 20 16M10 40Q24 33 30 18M14 52Q28 38 42 24"/></g>'
      '<path d="M29.5 53.5Q38 45.5 50 51.5M70 51.5Q82 45.5 90.5 53.5" fill="none" stroke="#6E3C0C" stroke-width="3.4" stroke-linecap="round"/>'
      '<path d="M36 67.5Q44 59.5 53.5 67.5Q44 66.5 36 67.5ZM66.5 67.5Q76 59.5 84 67.5Q76 66.5 66.5 67.5Z" fill="#6E3C0C" stroke="#6E3C0C" stroke-width="3" stroke-linejoin="round"/>'
      '<path d="M62 79.5Q71.5 81 71 85.5Q70.5 89 64.5 90Q71.5 91.5 71 96Q70.5 100.5 61.5 101" fill="none" stroke="#6E3C0C" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/>'
      '<path d="M65 90L78 87.3V92.7Z" fill="#4C39C9" stroke="#4C39C9" stroke-width="1.5" stroke-linejoin="round"/>'
      '<path d="M79 90H100Q110 89.5 109.5 82Q108.5 75.5 102 76Q96.5 77 97 82Q98 86 102 85Q104.5 83.5 103 81.5" fill="none" stroke="#3F8DE8" stroke-width="4.8" stroke-linecap="round"/>'
      '<path d="M79 90H100Q110 89.5 109.5 82Q108.5 75.5 102 76Q96.5 77 97 82Q98 86 102 85" fill="none" stroke="#E64FB4" stroke-width="4.8" stroke-dasharray="4 4"/>'
      '<rect x="68" y="28.4" width="6" height="5.2" rx="0.8" fill="#E8455F" transform="rotate(-30 71 31)"/>'
      '<rect x="37" y="108.4" width="6" height="5.2" rx="0.8" fill="#FFE047" transform="rotate(-30 40 111)"/>'
      '<rect x="75" y="107.9" width="6" height="5.2" rx="0.8" fill="#3A6FE0" transform="rotate(5 78 110.5)"/></svg>';
}
