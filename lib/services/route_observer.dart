import 'package:flutter/widgets.dart';

final appRouteObserver = AppRouteObserver();

class AppRouteObserver extends RouteObserver<PageRoute> {
  // A map can be several routes below the form. Each covered map compares
  // its own snapshot on return, so opening a preview cannot consume the reset.
  int _publicationRevision = 0;
  int get publicationRevision => _publicationRevision;

  void didPublishEventOrMapRequest() => _publicationRevision++;
}
