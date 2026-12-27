// SMASH-IT-OUT fork: the update card and the update token (src/smash_update.rs).
// The Rust side checks SMASH-IT-OUT/rustdesk-releases and, when a newer build is
// there, sets the update url to `smash:V1.<n>`.
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../common.dart';
import '../models/platform_model.dart';

const String kSmashUpdatePrefix = 'smash:';
const String kOptionSmashUpdateToken = 'smash-update-token';

bool isSmashUpdate(String updateUrl) => updateUrl.startsWith(kSmashUpdatePrefix);

String smashUpdateTag(String updateUrl) =>
    updateUrl.substring(kSmashUpdatePrefix.length);

/// Windows: download, check and swap in the new EXE; the app closes and the new
/// version starts. Android: open the APK download in the browser.
Future<void> runSmashUpdate() async {
  if (isWindows) {
    showToast(translate('Downloading the update...'));
    final err = await bind.mainGetCommon(key: 'smash-update-install');
    if (err.isNotEmpty) showToast(err);
    return;
  }
  final link = await bind.mainGetCommon(key: 'smash-update-apk-link');
  if (link.startsWith('https://')) {
    await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
  } else {
    showToast(link);
  }
}

/// A token typed here wins over the one BuildBot baked into the build.
void showSmashUpdateTokenDialog() {
  final controller = TextEditingController(
      text: bind.mainGetLocalOption(key: kOptionSmashUpdateToken));
  gFFI.dialogManager.show((setState, close, context) {
    submit() async {
      await bind.mainSetLocalOption(
          key: kOptionSmashUpdateToken, value: controller.text.trim());
      close();
    }

    return CustomAlertDialog(
      title: Text(translate('Update token')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(translate(
            'A read-only GitHub token for SMASH-IT-OUT/rustdesk-releases. Leave empty to use the one built in.')),
        const SizedBox(height: 8),
        TextField(controller: controller, obscureText: true, autofocus: true),
      ]),
      actions: [
        dialogButton('Cancel', onPressed: close, isOutline: true),
        dialogButton('OK', onPressed: submit),
      ],
      onSubmit: submit,
      onCancel: close,
    );
  });
}
