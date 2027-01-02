package com.ffmpegpp.ffmpegpp_gui

import android.view.KeyEvent
import androidx.compose.runtime.*

@Composable
internal fun PageShortcuts(app: MobileApp, context: ShortcutContext, onAction: (String) -> Unit) {
    val handle by rememberUpdatedState(onAction)
    LaunchedEffect(app, context) {
        app.pageShortcuts.collect { action ->
            // AnimatedContent keeps the outgoing page mounted during transitions.
            if (action.context == context && context.route == app.route) handle(action.id)
        }
    }
}

internal fun shortcutKeys(event: KeyEvent): List<String>? {
    if (event.action != KeyEvent.ACTION_DOWN || event.repeatCount > 0 || KeyEvent.isModifierKey(event.keyCode) ||
        event.isSystem || event.keyCode == KeyEvent.KEYCODE_UNKNOWN) return null
    return buildList {
        if (event.isCtrlPressed) add("Control")
        if (event.isShiftPressed) add("Shift")
        if (event.isAltPressed) add("Alt")
        if (event.isMetaPressed) add("Meta")
        add(KeyEvent.keyCodeToString(event.keyCode).removePrefix("KEYCODE_"))
    }
}
