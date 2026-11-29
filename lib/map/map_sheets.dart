import 'package:material_ui/material_ui.dart';
import '../app_language.dart';
import '../app_theme.dart';
import '../places.dart';

/// The saved places on this floor: tap one to preview it as a goal, or delete it. Returns the place
/// tapped. [onFloors] opens the floors (the sheet closes first: one sheet at a time).
Future<Place?> pickPlace(BuildContext context, PlaceBook placeBook, {required VoidCallback onFloors}) =>
    showModalBottomSheet<Place>(context: context, showDragHandle: true,
      builder: (context) => ListenableBuilder(listenable: placeBook, builder: (context, _) {
        final places = placeBook.usable;
        final floor = placeBook.floor;
        return SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(context.strings.places, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
              // A building's floors each have their own map: name this one to keep its places apart.
              if (placeBook.currentMap != null) ActionChip(key: const Key('floor-name'),
                avatar: const Icon(Icons.layers_outlined, size: 18),
                label: Text(floor ?? context.strings.nameThisFloor), onPressed: () {
                  Navigator.pop(context);
                  onFloors();
                }),
            ]),
            if (placeBook.elsewhere > 0) Text(context.strings.placesOnOtherFloors(placeBook.elsewhere),
              key: const Key('places-elsewhere'), style: TextStyle(color: context.muted)),
            const SizedBox(height: 4),
            Text(places.isEmpty ? context.strings.noPlacesYet : context.strings.tapPlacePreview,
              style: TextStyle(color: context.muted)),
            const SizedBox(height: 8),
            for (final place in places) ListTile(
              key: Key('place-${place.name}'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.place_outlined, color: Color(0xFF6A1B9A)),
              title: Text(place.name),
              subtitle: Text('x ${place.x.toStringAsFixed(2)} · y ${place.y.toStringAsFixed(2)}'),
              onTap: () => Navigator.pop(context, place),
              trailing: IconButton(tooltip: context.strings.deleteNamed(place.name), icon: const Icon(Icons.delete_outline),
                onPressed: () => placeBook.remove(place.name)),
            ),
          ])));
      }));

/// The building's floors: name this one ([onNameFloor], after the sheet closes), or pick another floor
/// whose map the robot should load. Returns that floor's key. A floor can be switched to only with its map
/// file, a map loader on the robot ([canLoad]), and no trip running ([busy]) or switch under way.
Future<String?> pickFloor(BuildContext context, PlaceBook placeBook,
    {required bool canLoad, required bool busy, required bool switching, required Future<void> Function() onNameFloor}) =>
    showModalBottomSheet<String>(context: context, showDragHandle: true,
      builder: (context) => ListenableBuilder(listenable: placeBook, builder: (context, _) {
        final here = placeBook.currentMap;
        final others = [for (final e in placeBook.floors.entries) if (e.key != here) e];
        return SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.strings.floors, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
            const SizedBox(height: 8),
            ListTile(key: const Key('floor-here'), contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.my_location),
              title: Text(placeBook.floor ?? context.strings.noFloorName),
              subtitle: Text(placeBook.floors[here]?.mapFile ?? context.strings.mapShownNow),
              trailing: TextButton(onPressed: here == null ? null : () async {
                Navigator.pop(context);
                await onNameFloor();
              }, child: Text(placeBook.floor == null ? context.strings.name : context.strings.edit))),
            for (final e in others) ListTile(key: Key('floor-${e.value.name}'), contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.layers_outlined),
              title: Text(e.value.name),
              subtitle: Text(e.value.mapFile == null ? context.strings.noMapFileFloor
                  : !canLoad ? context.strings.noMapLoader
                  : busy ? context.strings.finishTripFirst : e.value.mapFile!),
              trailing: FilledButton.tonal(key: Key('floor-switch-${e.value.name}'),
                onPressed: e.value.mapFile == null || !canLoad || busy || switching ? null
                    : () => Navigator.pop(context, e.key),
                child: Text(context.strings.switchFloor))),
            if (others.isEmpty) Padding(padding: const EdgeInsets.only(top: 4),
              child: Text(context.strings.floorsHelp, style: TextStyle(color: context.muted))),
          ])));
      }));

/// How the person tells where the robot is after a floor change.
sealed class WhereNow {}

/// At a saved place.
class AtPlace extends WhereNow {
  AtPlace(this.place);
  final Place place;
}

/// Pick the spot on the map; [search] first matches the laser against the whole map.
class OnMap extends WhereNow {
  OnMap({this.search = false});
  final bool search;
}

/// After a floor change localization does not know where the robot is: at one of [places], found
/// automatically (when the robot has a laser, [canSearch]), or shown on the map. Null when dismissed.
Future<WhereNow?> askWhereNow(BuildContext context, String floor, List<Place> places, {required bool canSearch}) =>
    showModalBottomSheet<WhereNow>(context: context, showDragHandle: true,
      builder: (context) => SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.strings.onFloorWhere(floor), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
          const SizedBox(height: 4),
          Text(context.strings.localizeHint, style: TextStyle(color: context.muted)),
          const SizedBox(height: 8),
          for (final p in places) ListTile(key: Key('where-${p.name}'), contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.place_outlined, color: Color(0xFF6A1B9A)), title: Text(context.strings.atPlace(p.name)),
            onTap: () => Navigator.pop(context, AtPlace(p))),
          // Matches the laser against the new floor's map; the result is shown to check before it is set.
          if (canSearch) ListTile(key: const Key('where-find'), contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.travel_explore), title: Text(context.strings.findAutomatically),
            subtitle: Text(context.strings.findAutoHint),
            onTap: () => Navigator.pop(context, OnMap(search: true))),
          ListTile(key: const Key('where-on-map'), contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.my_location), title: Text(context.strings.showOnMap),
            onTap: () => Navigator.pop(context, OnMap())),
        ]))));
