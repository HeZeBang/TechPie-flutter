import 'package:flutter/material.dart';

import '../../components/tp_banner.dart';
import '../../models/oa_gym.dart';
import '../../theme/theme.dart';

class GymMessageCard extends StatelessWidget {
  const GymMessageCard({
    super.key,
    required this.message,
    required this.isError,
  });

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    return TpBanner(
      tone: isError ? TpBannerTone.danger : TpBannerTone.info,
      icon: isError ? TpIcons.info : TpIcons.checkCircle,
      message: message,
    );
  }
}

String gymFormatDate(DateTime date) => '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

IconData gymSportIcon(OaSport sport) => switch (sport) {
      OaSport.badminton => TpIcons.activity,
      OaSport.pingpong => TpIcons.circleDot,
      OaSport.tennis => TpIcons.activity,
      OaSport.pickleball => TpIcons.circleDot,
    };

const Set<String> _parentVenueNames = {
  '所有场地',
  '室内羽毛球场',
  '室内乒乓球场',
  '网球场',
  '匹克球场',
};

Map<OaSport, List<String>> gymVenuesBySport(
  Iterable<String> venues,
  Set<OaSport> sports,
) {
  final result = <OaSport, List<String>>{
    for (final sport in sports) sport: <String>[],
  };
  for (final item in venues) {
    if (_parentVenueNames.contains(item)) continue;
    for (final sport in sports) {
      if (oaVenueMatchesSport(item, sport)) result[sport]!.add(item);
    }
  }
  return result;
}

List<String> gymVenuesForSports(
  Iterable<String> venues,
  Set<OaSport> sports,
) =>
    venues
        .where(
          (venue) =>
              !_parentVenueNames.contains(venue) &&
              sports.any((sport) => oaVenueMatchesSport(venue, sport)),
        )
        .toList();
