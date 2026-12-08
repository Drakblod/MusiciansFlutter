import 'package:flutter/material.dart';

import '../models/sub_request.dart';
import '../utils/sub_request_map_target.dart';

class ShowSubRequestOnMapButton extends StatelessWidget {
  const ShowSubRequestOnMapButton({super.key, required this.request});

  final SubRequest request;

  @override
  Widget build(BuildContext context) =>
      request.showOnMapView == false ? const SizedBox.shrink() : TextButton.icon(
        icon: const Icon(Icons.map_outlined, size: 18),
        label: const Text('Show on Map'),
        onPressed: () {
          final target = SubRequestMapTarget.fromRequest(request);
          if (target == null) {
            showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Map location unavailable'),
                content: const Text(
                  'An exact location is unavailable because this request has no verified coordinates.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ],
              ),
            );
            return;
          }
          Navigator.of(context).pushNamed('/gig-map', arguments: target);
        },
      );
}
