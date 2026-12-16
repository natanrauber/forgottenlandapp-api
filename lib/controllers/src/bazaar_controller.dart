import 'dart:io';

import 'package:forgottenlandapp_adapters/adapters.dart';
import 'package:forgottenlandapp_models/models.dart';
import 'package:forgottenlandapp_utils/utils.dart';
import 'package:shelf/shelf.dart';
import 'package:universal_html/controller.dart';

abstract class IBazaarController {
  Future<Response> get(Request request);
}

class BazaarController implements IBazaarController {
  BazaarController(this.databaseClient);

  final IDatabaseClient databaseClient;

  @override
  Future<Response> get(Request request) async {
    try {
      int page = 1;
      Bazaar bazaar = Bazaar();
      List<dynamic> auctions = <dynamic>[];
      List<dynamic> auxList = <dynamic>[];

      final WindowController controller = WindowController();

      do {
        auxList.clear();
        int? statusCode;
        await controller.openHttp(
          method: 'GET',
          uri: Uri.parse(
            'https://www.tibia.com/charactertrade/?subtopic=currentcharactertrades&filter_profession=1&currentpage=$page',
          ),
          onRequest: (HttpClientRequest request) {
            // Tibia.com serves a block/consent page (no auction cards)
            // to the default Dart user agent, which silently emptied
            // the bazaar. Identify as a browser instead.
            request.headers.set(
              HttpHeaders.userAgentHeader,
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
            );
            request.headers
                .set(HttpHeaders.acceptLanguageHeader, 'en-US,en;q=0.9');
          },
          onResponse: (HttpClientResponse response) {
            statusCode = response.statusCode;
          },
        );
        if (statusCode != null && statusCode != HttpStatus.ok) {
          throw HttpException(
            'Tibia.com character trades page $page returned HTTP $statusCode',
          );
        }
        auxList.addAll(controller.window.document
            .querySelectorAll('div.Auction')
            .toList());
        // Log what the scrape actually saw so an empty bazaar is
        // diagnosable from the deploy logs instead of silent.
        final String? bodyText =
            controller.window.document.querySelector('body')?.text;
        final RegExpMatch? results =
            RegExp(r'Results:\s*([\d,]+)').firstMatch(bodyText ?? '');
        print(
          'bazaar scrape page $page: HTTP $statusCode, '
          '${auxList.length} auction cards, '
          'results=${results?.group(1) ?? 'unknown'}',
        );
        auctions.addAll(auxList.toList());
        page++;
      } while (auctions.length % 25 == 0 && auxList.isNotEmpty);

      bazaar = Bazaar.fromListDivElement(auctions);
      print(
        'bazaar scrape: ${auctions.length} cards -> '
        '${bazaar.auctions.length} auctions parsed',
      );

      return ApiResponse.success(data: bazaar.toJson());
    } catch (e) {
      return ApiResponse.error(e);
    }
  }
}
