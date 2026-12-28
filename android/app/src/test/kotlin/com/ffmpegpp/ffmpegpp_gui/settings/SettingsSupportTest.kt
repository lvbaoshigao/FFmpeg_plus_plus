package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SettingsSupportTest {
    @Test fun searchMatchesAliasesAndPreservesOrder() {
        val items = listOf(
            SettingSearchItem("theme", "Appearance", "主题", "外观", listOf("theme", "liquid")),
            SettingSearchItem("cache", "Advanced", "缓存", "清理", listOf("cache")),
        )
        assertEquals(listOf("theme"), filterSettingItems(SettingsQuery("LIQUID"), items).map { it.id })
        assertEquals(listOf("theme", "cache"), filterSettingItems(SettingsQuery(""), items).map { it.id })
    }

    @Test fun fuzzyAndAliasMatchesRequireEveryTermAndRankVisibleText() {
        val items = listOf(
            SettingSearchItem("wall", "Appearance", "Wallpaper", "", listOf("background")),
            SettingSearchItem("bg", "Editor", "Background", "", listOf("canvas")),
        )
        assertEquals(listOf("bg", "wall"), filterSettingItems(SettingsQuery("background"), items).map { it.id })
        assertEquals(listOf("bg"), filterSettingItems(SettingsQuery("canvas，壁纸"), items).map { it.id })
        assertEquals(listOf("wall"), filterSettingItems(SettingsQuery("wallpaepr"), items).map { it.id })
        assertEquals(emptyList<String>(), filterSettingItems(SettingsQuery("Edtior"), items).map { it.id })
        assertEquals(listOf(2..10), SettingsQuery("font size").highlights("A Font Size"))
    }

    @Test fun highlightsMergeOverlappingAndAdjacentMatches() {
        assertEquals(listOf(0..4, 6..10), SettingsQuery("ass glass").highlights("Glass Glass"))
        assertEquals(listOf(0..4), SettingsQuery("色 主题 渐变").highlights("渐变主题色"))
    }

    @Test fun settingsCanBeFoundByFullControlLabelsInEitherLanguage() {
        val controls = mapOf(
            "莫奈取色" to "theme", "自定义双色" to "theme", "辅色" to "theme", "颜色选择器" to "theme",
            "Monet colors" to "theme", "Custom pair" to "theme", "Secondary" to "theme",
            "渐变终点颜色" to "theme", "Gradient end color" to "theme", "磨砂玻璃" to "theme", "莫奈" to "theme", "Monet" to "theme",
            "导航栏液态玻璃" to "navigationStyle", "Liquid glass navigation" to "navigationStyle",
            "菜单栏显示项" to "navigationStyle", "Hide queue" to "navigationStyle", "Task progress" to "navigationStyle",
            "菜单栏位置" to "navigationStyle", "拖动对齐网格" to "nodeEditorStyle", "Zoom controls" to "nodeEditorStyle",
            "网格样式" to "nodeEditorStyle", "吸附网格" to "nodeEditorStyle", "自由拖动" to "nodeEditorStyle",
            "画布 点阵" to "nodeEditorStyle", "线条" to "nodeEditorStyle", "隐藏网格" to "nodeEditorStyle",
            "Grid style" to "nodeEditorStyle", "Hidden grid" to "nodeEditorStyle", "Drag nodes freely" to "nodeEditorStyle",
            "复制所选元素" to "shortcuts", "canvas_paste" to "shortcuts", "Copy selection" to "shortcuts",
            "最高刷新率" to "display", "解析线程数" to "tasks", "发送测试通知" to "tasks",
            "启动时检查更新" to "updateSource", "日志保存目录" to "debug", "默认输出目录" to "output",
        )
        for (chinese in listOf(true, false)) {
            val items = settingDestinations.map { it.searchItem(chinese) }
            for ((label, expected) in controls) {
                assertTrue(label, filterSettingItems(SettingsQuery(label), items).any { it.id == expected })
            }
        }
    }

    @Test fun editorGridDefaultsToDotsForMissingOrUnknownPreferences() {
        val prefs = JSONObject().put("nodeSnap", false).put("canvasBg", "gray")
        assertEquals("dots", prefs.nodeGridStyle())
        assertEquals("dots", prefs.put("nodeGridStyle", "unknown").nodeGridStyle())
        for (style in listOf("dots", "lines", "none")) {
            val reloaded = JSONObject(prefs.put("nodeGridStyle", style).toString())
            assertEquals(style, reloaded.nodeGridStyle())
            assertFalse(reloaded.getBoolean("nodeSnap"))
            assertEquals("gray", reloaded.getString("canvasBg"))
        }
    }

    @Test fun invalidSemverIsRejectedAndOrderingDoesNotOverflow() {
        assertFalse(isReleaseNewer("06.1.1", "1.0.0"))
        assertFalse(isReleaseNewer("1.0.0-beta.01", "0.9.0"))
        assertTrue(isReleaseNewer("900000000000.1.1", "1.0.0"))
        assertEquals(0, compareReleaseVersions("2.1.0-rc001", "2.1.0-rc.1"))
    }

    @Test fun semverHandlesBetaAndStable() {
        assertTrue(isReleaseNewer("6.0.0", "6.0.0-beta3"))
        assertTrue(isReleaseNewer("6.0.0-beta10", "6.0.0-beta9"))
        assertFalse(isReleaseNewer("v6.0.0-beta2", "6.0.0-beta3"))
        assertEquals(0, compareReleaseVersions("6.0.0+2", "v6.0.0"))
    }

    @Test fun refreshRateLabelsIgnoreRoundingNoiseAndInvalidReadings() {
        assertEquals("120 Hz", refreshRateLabel(119.99f))
        assertEquals("59.9 Hz", refreshRateLabel(59.94f))
        assertEquals(null, refreshRateLabel(Float.NaN))
        assertEquals(null, refreshRateLabel(0f))
        assertEquals(null, refreshRateLabel(null))
    }

    @Test fun navigationKeepsMandatoryItemsAndRemembersPluginChoiceAcrossDisableAndReload() {
        val settings = JSONObject().put("mobileNavShowProject", false).put("mobileNavShowSettings", false)
        for (route in listOf("project", "settings")) {
            assertEquals(null, mobileNavPreference(route))
            assertTrue(mobileNavVisible(settings, route))
        }
        assertFalse(mobileNavVisible(settings, "plugins"))
        settings.put("pluginsEnabled", true)
        for (route in listOf("queue", "library", "plugins")) {
            assertTrue(mobileNavVisible(settings, route))
            settings.put(checkNotNull(mobileNavPreference(route)), false)
        }
        settings.put("pluginsEnabled", false)
        val restored = JSONObject(settings.toString()).put("pluginsEnabled", true)
        for (route in listOf("queue", "library", "plugins")) assertFalse(mobileNavVisible(restored, route))
        assertTrue(mobileNavVisible(restored.put("mobileNavShowQueue", "invalid"), "queue"))
    }

    @Test fun importedNavigationPreferencesCanBeOverridden() {
        val prefs = JSONObject().put("pluginsEnabled", true)
            .put("mobile_nav_show_config_library", false).put("mobile_nav_show_plugins", false)
        for (route in listOf("library", "plugins")) {
            assertFalse(mobileNavVisible(prefs, route))
            prefs.put(checkNotNull(mobileNavPreference(route)), true)
            assertTrue(mobileNavVisible(prefs, route))
        }
    }

    @Test fun themePresetsSelectNavigationWithoutChangingCardMaterialOrColors() {
        val glass = navigationPresetValues("liquidGlass")
        val monet = navigationPresetValues("material")
        assertEquals(mapOf("themeStyle" to "glass", "themePreset" to "liquidGlass"), glass)
        assertEquals(mapOf("themeStyle" to "material", "themePreset" to "material"), monet)
        val custom = JSONObject().put("cardMaterial", "solid").put("glassBlur", 30.0)
            .put("useDynamicColor", false).put("mobileNavLiquidGlassEnabled", false)
        val restored = custom.withChanges(monet).withChanges(glass)
        assertEquals("solid", restored.getString("cardMaterial"))
        assertEquals(30.0, restored.getDouble("glassBlur"), .01)
        assertFalse(restored.getBoolean("mobileNavLiquidGlassEnabled"))
        assertFalse(restored.getBoolean("useDynamicColor"))
    }

    @Test fun canvasClipboardUsesEditorDefaultsAndParticipatesInConflicts() {
        val copy = shortcutSpecs.single { it.id == "canvas_copy" }
        val paste = shortcutSpecs.single { it.id == "canvas_paste" }
        assertEquals(ShortcutContext.Canvas, copy.context)
        assertEquals(ShortcutContext.Canvas, paste.context)
        assertEquals(listOf("Control", "C"), copy.default)
        assertEquals(listOf("Control", "V"), paste.default)
        assertEquals(copy, shortcutConflict(paste, listOf("Ctrl", "c"), emptyMap()))
        assertEquals(null, shortcutConflict(paste, copy.default, mapOf(copy.id to emptyList())))
    }

    @Test fun keyboardConflictsRespectGlobalAndPageScopes() {
        val project = shortcutSpecs.first { it.id == "project_select_all" }
        assertEquals(null, shortcutConflict(project, project.default, emptyMap()))
        assertEquals("nav_queue", shortcutConflict(project, listOf("2", "ctrl"), emptyMap())?.id)
        assertEquals(null, shortcutConflict(project, emptyList(), emptyMap()))
        assertEquals(null, shortcutConflict(project, listOf("Control", "2"), mapOf("nav_queue" to emptyList())))
        assertTrue(shortcutSpecs.all { shortcutConflict(it, it.default, emptyMap()) == null })
    }

    @Test fun shortcutsResolveOnlyOnTheirPageAndKeepSavedOverrides() {
        val ctrlF = setOf("CONTROL", "F")
        val ctrlA = setOf("CONTROL", "SHIFT", "A")
        assertEquals("project_search", shortcutAction("project", null, ctrlF)?.id)
        assertEquals("library_search", shortcutAction("library", null, ctrlF)?.id)
        assertEquals(null, shortcutAction("queue", null, ctrlF))
        assertEquals("queue_add_all", shortcutAction("project", null, ctrlA)?.id)
        assertEquals("canvas_deselect", editorAction(null, ctrlA))
        assertEquals(null, shortcutAction("editor", null, setOf("CONTROL", "SHIFT", "S")))
        assertEquals("queue_toggle_pause", shortcutAction("queue", null, setOf("CONTROL", "SHIFT", "P"))?.id)
        val custom = JSONObject().put("library_search", JSONArray())
            .put("queue_start_all", JSONArray(listOf("Ctrl", "m")))
            .put("project_search", JSONArray(listOf("Ctrl", "3")))
        assertEquals(null, shortcutAction("library", custom, ctrlF))
        assertEquals("queue_start_all", shortcutAction("queue", custom, setOf("CONTROL", "M"))?.id)
        assertEquals("project_search", shortcutAction("project", custom, setOf("CONTROL", "3"))?.id)
        assertEquals("nav_library", shortcutAction("queue", custom, setOf("CONTROL", "3"))?.id)
        assertEquals(SettingsGroup.Shortcuts, settingDestinations.single { it.id == "shortcuts" }.group)
    }

    @Test fun updateFeedsFilterPrereleasesAndUseMatchingMirrorNotes() {
        val releases = listOf(MobileRelease("2.0.0-beta2", "", "preview"), MobileRelease("1.2.0", "", "notes"),
            MobileRelease("1.0.0", ""), MobileRelease("3.0.0", "", beta = true), MobileRelease("n/a", ""))
        assertEquals("1.2.0", eligibleRelease(releases, false)?.tag)
        assertEquals("3.0.0", eligibleRelease(releases, true)?.tag)
        assertEquals("notes", mirrorRelease("<SPAN id='filename'>App v1.2.0</span>", releases, false)?.notes)
        assertEquals(null, mirrorRelease("<span id='filename'>v2.0.0-beta2</span>", releases, false))
        assertEquals(null, mirrorRelease("no version here", releases, true))
    }

    @Test fun updateMetadataRejectsUnrelatedUrlsAndInvalidHashes() {
        assertEquals(null, githubUrl("http://github.com/lvbaoshigao/FFmpeg_plus_plus/releases/a.apk"))
        assertEquals(null, githubUrl("https://other.example/releases/Android.apk"))
        val url = REPOSITORY_WEB + "/releases/download/v1.2.3/example.apk"
        assertEquals(url, githubUrl(url))
        assertEquals(null, releaseChecksum("short"))
        assertEquals("a".repeat(64), releaseChecksum("A".repeat(64) + "  example.apk"))
    }

    @Test fun cleanupSkipsUnrelatedFilesRecentlyUsedAndSymlinkTargets() {
        val root = java.nio.file.Files.createTempDirectory("cleanups").toFile()
        try {
            val cache = root.resolve("cache").apply { mkdir() }
            val data = root.resolve("data").apply { mkdir() }
            val old = cache.resolve("preview-1.jpg").apply { createNewFile(); setLastModified(1L) }
            cache.resolve("node-frame-2.jpg").createNewFile()
            val media = cache.resolve("project.mp4").apply { createNewFile(); setLastModified(1L) }
            val font = data.resolve("fonts").apply { mkdir() }.resolve("import.ttf").apply { createNewFile() }
            java.nio.file.Files.createSymbolicLink(cache.resolve("updates").toPath(), data.toPath())
            val now = System.currentTimeMillis()
            assertEquals(listOf(old), cleanupCandidates(cache, data, CleanupScope.Temporary, now))
            assertEquals(listOf(font), cleanupCandidates(cache, data, CleanupScope.Appearance, now))
            assertTrue(media.exists())
        } finally {
            java.nio.file.Files.deleteIfExists(root.resolve("cache/updates").toPath())
            root.deleteRecursively()
        }
    }

    @Test fun categoriesCoverMobileSectionsAndExposeEnglishAndChineseAliases() {
        assertEquals(SettingsGroup.entries.toSet(), settingDestinations.map { it.group }.toSet())
        assertEquals(settingDestinations.size, settingDestinations.distinctBy { it.id }.size)
        val en = settingDestinations.map { it.searchItem(false) }
        val zh = settingDestinations.map { it.searchItem(true) }
        for ((query, id) in mapOf("夜间模式" to "theme", "font size" to "font", "自动保存" to "nodeEditorStyle",
            "oppo 流体云" to "tasks", "hotkey" to "shortcuts", "预加载" to "preload", "github beta" to "updateSource")) {
            for (catalog in listOf(en, zh)) assertTrue(query, filterSettingItems(SettingsQuery(query), catalog).any { it.id == id })
        }
    }

    @Test fun updateFileNameCannotEscapeDownloads() {
        assertEquals("release.apk", safeUpdateFileName("release.apk"))
        assertEquals("evil.apk", safeUpdateFileName("../evil"))
        assertEquals("ffmpegpp-update.apk", safeUpdateFileName("../"))
    }
}
