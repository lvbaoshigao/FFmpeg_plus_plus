import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/settings_page.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_strings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  for (final status in [200, 401]) {
    testWidgets(
      'draft ping and discovery keep saved config unchanged on HTTP $status',
      (tester) async {
        final state = AppState();
        addTearDown(state.dispose);
        state.config
          ..language = 'en'
          ..cardStyle = 'gray'
          ..aiApiUrl = 'https://saved.example/v1/chat/completions'
          ..aiApiKey = 'saved-key'
          ..aiProvider = 'openai';
        final saved = state.config.toJson();
        final requests =
            <
              ({
                String path,
                String? query,
                String? authorization,
                String? custom,
              })
            >[];
        late HttpServer server;
        await tester.runAsync(() async {
          server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          server.listen((request) async {
            requests.add((
              path: request.uri.path,
              query: request.uri.queryParameters['version'],
              authorization: request.headers.value('authorization'),
              custom: request.headers.value('x-draft'),
            ));
            request.response
              ..statusCode = status
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(
                  status == 200
                      ? {
                          'data': [
                            {'id': 'verified-model'},
                          ],
                        }
                      : {'error': 'unauthorized'},
                ),
              );
            await request.response.close();
          });
        });
        addTearDown(() => server.close(force: true));
        final draft = AiProfile(
          apiUrl:
              'http://127.0.0.1:${server.port}/custom/v2/responses?version=7',
          apiKey: 'draft-key',
          useResponsesApi: true,
          customHeaders: {'X-Draft': 'preserved'},
        );
        final draftSaved = draft.toJson();
        late BuildContext caller;
        await tester.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: state,
            child: MaterialApp(
              home: Builder(
                builder: (context) {
                  caller = context;
                  return const Scaffold(body: Text('Settings host'));
                },
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => pingAi(caller, state, AppStrings.en, profile: draft),
        );
        await tester.pump();
        expect(requests.single.path, '/custom/v2/models');
        expect(requests.single.query, '7');
        expect(requests.single.authorization, 'Bearer draft-key');
        expect(requests.single.custom, 'preserved');
        expect(state.config.toJson(), saved);
        expect(draft.toJson(), draftSaved);
        List<String>? discovered;
        await tester.runAsync(
          () => listAiModels(
            caller,
            state,
            AppStrings.en,
            profile: draft,
            onPicked: (_) {},
            onListed: (ids) => discovered = ids,
          ),
        );
        await tester.pumpAndSettle();
        expect(requests.length, 2);
        expect(discovered, status == 200 ? ['verified-model'] : isNull);
        expect(state.config.toJson(), saved);
        expect(draft.toJson(), draftSaved);
        if (status == 200) {
          expect(find.text('verified-model'), findsOneWidget);
          Navigator.of(caller).pop();
          await tester.pumpAndSettle();
        } else {
          expect(
            find.textContaining('You can add a model ID manually'),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 4));
      },
    );
  }
}
