package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

@Composable
fun PageHeader(title: String, subtitle: String? = null, onBack: (() -> Unit)? = null,
               actions: @Composable RowScope.() -> Unit = {}) {
    val large = LocalStyle.current == Appearance.Miuix && onBack == null
    val app = LocalMobile.current
    Row(Modifier.fillMaxWidth().defaultMinSize(minHeight = 64.dp)
        .padding(start = if (onBack == null) 20.dp else 4.dp, end = 8.dp, top = if (large) 16.dp else 4.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (onBack != null) IconButton(onClick = onBack) {
            Icon(Icons.AutoMirrored.Rounded.ArrowBack, app.t("返回", "Back"))
        }
        Column(Modifier.weight(1f).padding(end = 4.dp)) {
            Text(title, Modifier.semantics { heading() }, maxLines = 2, overflow = TextOverflow.Ellipsis,
                style = if (large) MaterialTheme.typography.headlineMedium else MaterialTheme.typography.titleLarge)
            if (!subtitle.isNullOrBlank()) Text(subtitle, color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        actions()
    }
}

@Composable
fun Panel(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    val prefs = LocalMobile.current.settings
    val material = prefs.optString("cardMaterial", if (LocalStyle.current == Appearance.Glass) "liquidGlass" else "solid")
    val glass = material == "liquidGlass" || material == "transparentLiquidGlass"
    val colors = MaterialTheme.colorScheme
    val opacity = prefs.optDouble("cardOpacity", 1.0).toFloat().coerceIn(.45f, 1f) * when (material) {
        "transparentLiquidGlass" -> .65f
        "liquidGlass" -> .83f
        "frosted" -> .93f
        else -> 1f
    }
    val edge = when {
        prefs.optBoolean("borderEnabled") -> BorderStroke(prefs.optDouble("borderWidth", 1.0).toFloat().coerceIn(.5f, 4f).dp,
            Color(prefs.optLong("borderColor", 0xFF9E9E9E).toInt()))
        glass -> BorderStroke(1.dp, Brush.linearGradient(listOf(Color.White.copy(alpha = .52f),
            colors.outlineVariant.copy(alpha = .26f), colors.primary.copy(alpha = .12f))))
        else -> null
    }
    Surface(modifier.fillMaxWidth(), shape = MaterialTheme.shapes.medium,
        color = colors.surface.copy(alpha = opacity), contentColor = colors.onSurface,
        border = edge, tonalElevation = if (LocalStyle.current == Appearance.Material) 2.dp else 0.dp) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp), content = content)
    }
}

@Composable
private fun RowScope.RowLabels(title: String, summary: String?) {
    Column(Modifier.weight(1f).padding(vertical = 8.dp, horizontal = 2.dp)) {
        Text(title, style = MaterialTheme.typography.bodyLarge)
        if (!summary.isNullOrBlank()) Text(summary, style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
fun SettingRow(title: String, summary: String? = null, onClick: (() -> Unit)? = null,
               trailing: @Composable () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp)
        .then(if (onClick == null) Modifier else Modifier.clickable(role = Role.Button, onClick = onClick)),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        RowLabels(title, summary)
        trailing()
    }
}

@Composable
fun ToggleRow(title: String, checked: Boolean, summary: String? = null, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).toggleable(checked, role = Role.Switch, onValueChange = onChange),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        RowLabels(title, summary)
        Switch(checked, onCheckedChange = null)
    }
}

@Composable
fun ConfirmDialog(title: String, message: String, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    val app = LocalMobile.current
    AlertDialog(onDismissRequest = onDismiss, title = { Text(title) },
        text = { Text(message, Modifier.verticalScroll(rememberScrollState())) },
        confirmButton = { TextButton(onClick = onConfirm) { Text(app.t("确认", "Confirm")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(app.t("取消", "Cancel")) } })
}

@Composable
fun TextEntryDialog(title: String, initial: String, onDismiss: () -> Unit, onSave: (String) -> Unit) {
    val app = LocalMobile.current
    var text by rememberSaveable(initial) { mutableStateOf(initial) }
    AlertDialog(onDismissRequest = onDismiss, title = { Text(title) }, text = {
        OutlinedTextField(text, { text = it }, label = { Text(title) }, singleLine = true, modifier = Modifier.fillMaxWidth())
    }, confirmButton = { TextButton(onClick = { onSave(text.trim()) }, enabled = text.isNotBlank()) {
        Text(app.t("保存", "Save"))
    } }, dismissButton = { TextButton(onClick = onDismiss) { Text(app.t("取消", "Cancel")) } })
}
