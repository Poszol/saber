// Poszol: search in the handwriting of the notes (Zoli 2026-12-17).
// The recognized text comes from the recognizer's index (poszol_ocr.dart);
// accents and case do not matter ("folyo" finds "folyó").

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/poszol_ocr.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/pages/editor/editor.dart';

/// The magnifier in the top bar of the note lists.
class PoszolSearchButton extends StatelessWidget {
  const PoszolSearchButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: const Icon(Icons.search),
      tooltip: 'Keresés az írásban',
      onPressed: () async {
        final filePath = await showSearch<String?>(
          context: context,
          delegate: _HandwritingSearch(),
        );
        if (filePath != null && context.mounted) {
          context.push(RoutePaths.editFilePath(filePath));
        }
      },
    );
  }
}

class _HandwritingSearch extends SearchDelegate<String?> {
  _HandwritingSearch() : super(searchFieldLabel: 'Keresés az írásban');

  @override
  List<Widget> buildActions(BuildContext context) => [
    if (query.isNotEmpty)
      IconButton(icon: const Icon(Icons.clear), onPressed: () => query = ''),
  ];

  @override
  Widget buildLeading(BuildContext context) => IconButton(
    icon: const BackButtonIcon(),
    onPressed: () => close(context, null),
  );

  @override
  Widget buildResults(BuildContext context) => _results(context);

  @override
  Widget buildSuggestions(BuildContext context) => _results(context);

  Widget _results(BuildContext context) {
    if (query.trim().isEmpty) {
      return const Center(child: Text('Írj be egy szót a jegyzeteidből'));
    }
    return FutureBuilder<List<OcrHit>>(
      future: PoszolOcr.search(
        query,
        exists: (path) => FileManager.doesFileExist(path + Editor.extension),
      ),
      builder: (context, snapshot) {
        final hits = snapshot.data;
        if (hits == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (hits.isEmpty) {
          return const Center(child: Text('Nincs találat'));
        }
        return ListView.builder(
          itemCount: hits.length,
          itemBuilder: (context, i) {
            final hit = hits[i];
            return ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text(p.basename(hit.filePath)),
              subtitle: Text(hit.snippet, maxLines: 2),
              onTap: () => close(context, hit.filePath),
            );
          },
        );
      },
    );
  }
}
