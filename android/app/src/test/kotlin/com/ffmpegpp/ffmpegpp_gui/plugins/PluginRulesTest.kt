package com.ffmpegpp.ffmpegpp_gui

import java.io.ByteArrayOutputStream
import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class PluginRulesTest {
    private val assets = listOf("src/main/assets", "app/src/main/assets", "android/app/src/main/assets")
        .map { File(it, "plugin_sdk") }.first { it.isDirectory }
    private val schemas by lazy { PluginSchemas { File(assets, it).readText() } }
    private fun demo(name: String) = File(assets, "examples__" + name + "__manifest.json").readBytes()
    private fun parse(bytes: ByteArray) = PluginManifest(pluginJson(bytes) as JSONObject, schemas)
    private fun zip(vararg paths: String): ByteArray = ByteArrayOutputStream().also { out ->
        ZipOutputStream(out).use { stream ->
            (listOf("manifest.json") + paths).forEach {
                stream.putNextEntry(ZipEntry(it)); stream.write(demo("language-ja")); stream.closeEntry()
            }
        }
    }.toByteArray()

    @Test fun studioToolsDoNotNeedWasmAndCannotOverridePlatformOnEnable() {
        val m = parse(demo("studio-tools"))
        val host = "6.0.0-beta3"
        m.checkInstall(host, false)
        val crop = m.nodes.first()
        val values = m.params(crop).getJSONObject("values")
        val input = JSONObject().put("width", 640).put("height", 360)
        assertEquals("crop=640:360:0:0", hostVideoOperation("video.crop", values, input, "video")
            .getJSONObject("options").getJSONArray("vf_filters").getString(0))
        assertThrows(IllegalArgumentException::class.java) { hostVideoOperation("video.crop", values.put("crop_x", 1), input, "video") }
        val defaults = JSONObject().put("axis", "vertical")
        assertEquals("vertical", m.params(m.nodes.last(), defaults).getJSONObject("values").getString("axis"))
        val changes = pluginThemeSettings(m.json.pluginItems("themes").first().getJSONObject("values"))
        assertEquals(22, (changes.getValue("pluginAppearance") as JSONObject).getInt("card_radius"))
        val windows = PluginManifest(m.json.copyJson().put("platforms", org.json.JSONArray(listOf("windows"))), schemas)
        assertFalse(windows.supported)
        assertThrows(IllegalArgumentException::class.java) { windows.checkInstall(host, false) }
        windows.checkInstall(host, true)
        assertThrows(IllegalArgumentException::class.java) { windows.checkInstall("5.0.0", true) }
        for (bad in listOf(emptyList(), listOf("android", "android"), listOf("other"))) {
            assertThrows(IllegalArgumentException::class.java) { PluginManifest(m.json.copyJson().put("platforms", org.json.JSONArray(bad)), schemas) }
        }
        crop.put("editor", "unknown")
        assertThrows(IllegalArgumentException::class.java) { PluginManifest(m.json.copyJson().put("Node_info", org.json.JSONArray().put(crop)), schemas) }
    }
    @Test fun allSdkExamplesMatchHostSchemas() {
        val examples = assets.listFiles()!!.filter { it.name.endsWith("__manifest.json") }
        assertTrue(examples.size >= 10)
        for (file in examples) {
            val manifest = parse(file.readBytes())
            assertTrue(manifest.id, manifest.compatible("6.0.0-beta3"))
            manifest.nodes.forEach {
                val params = manifest.params(it)
                assertTrue(pluginEqual(it, params.getJSONObject("_plugin").getJSONObject("snapshot")))
                assertTrue(pluginEqual(pluginForm(it.pluginItems("fields")), params.getJSONObject("values")))
            }
        }
    }
    @Test fun boundedZipRejectsAliasingAndTraversal() {
        assertArrayEquals(demo("language-ja"), readPluginZip(zip()).getValue("manifest.json"))
        for (path in listOf("../bad", "a//x", "AUX.txt", "dir/./bad", "/abs", "Manifest.json", "manifest.json/child")) {
            assertThrows(Exception::class.java) { readPluginZip(zip(path)) }
        }
        val damaged = zip()
        damaged[44] = (damaged[44].toInt() xor 1).toByte()
        assertThrows(Exception::class.java) { readPluginZip(damaged) }
    }
    @Test fun invalidJsonCannotChangeMetadata() {
        for (input in listOf("{\"x\":1,\"\\u0078\":2}", "[1,]", "{x:true}", "{}[]", "[999e999]", "[".repeat(40) + "]".repeat(40))) {
            assertThrows(Exception::class.java) { pluginJson(input.toByteArray()) }
        }
        val ai = pluginJson(demo("theme-ai")) as JSONObject
        ai.pluginItems("ai_configs").first().pluginItems("profiles").first().getJSONObject("profile").put("api_key", "ignored")
        assertThrows(Exception::class.java) { PluginManifest(ai, schemas) }
    }
    @Test fun marketSourcesAndReleasesStayBoundToTheirIdentity() {
        assertTrue(PluginSource("https://github.com/lvbaoshigao/fpp_plugin.git").builtin)
        assertThrows(Exception::class.java) { PluginSource("http://example.org/repo.json") }
        assertThrows(Exception::class.java) { PluginSource("https://user@example.org/repo.json") }
        assertThrows(Exception::class.java) { PluginSource(ref = "feature/../main") }
        val manifest = parse(demo("theme-ai"))
        val data = JSONObject().put("schema_version", 1).put("api_version", 1).put("id", manifest.id)
            .put("name", "Pack").put("summary", "Demo").put("author", JSONObject().put("name", "Author"))
            .put("version", manifest.version).put("app_version", manifest.json.getString("app_version"))
            .put("license", "MIT").put("tags", org.json.JSONArray().put("tools"))
            .put("source", JSONObject().put("repo", "https://github.com/test/demo.git")
                .put("path", ".").put("commit", "a".repeat(40)))
        val entry = MarketModule(data)
        entry.verify(manifest)
        assertEquals("test/demo", entry.github)
        assertThrows(Exception::class.java) { entry.verify(parse(demo("language-ja"))) }
        data.getJSONObject("source").put("path", "../bad")
        assertThrows(Exception::class.java) { MarketModule(data) }
    }
    @Test fun registryRoundTripAndPrivateDataIsolation() {
        val dir = java.nio.file.Files.createTempDirectory("plugin-disk").toFile()
        try {
            val disk = PluginDisk(dir, schemas) { _, _, _ -> fail("Unexpected image") }
            assertTrue(disk.load().isEmpty())
            val build = disk.stage(disk.inspect(zip()))
            val plugin = InstalledPlugin(build, enabled = true, verified = true)
            disk.commit(mapOf(plugin.id to plugin))
            val reloaded = disk.load().getValue(plugin.id)
            assertTrue(reloaded.enabled)
            assertFalse(reloaded.verified)
            assertEquals(plugin.manifest.version, reloaded.manifest.version)
            build.verify { _, _, _ -> fail("Unexpected image") }
            disk.writeData(plugin.id, "folder/file", byteArrayOf(1, 2)) {}
            assertArrayEquals(byteArrayOf(1, 2), disk.readData(plugin.id, "folder/file"))
            assertThrows(Exception::class.java) { disk.readData("another.id", "folder/file") }
            assertThrows(Exception::class.java) { disk.writeData(plugin.id, "../registry.json", byteArrayOf()) {} }
            assertThrows(Exception::class.java) { disk.writeData(plugin.id, "big", ByteArray(pluginIoLimit + 1)) {} }
            disk.clearData(plugin.id)
            build.asset("manifest.json").writeText("{}")
            assertThrows(Exception::class.java) { build.verify { _, _, _ -> } }
            disk.remove(build)
            assertFalse(build.directory.exists())
        } finally { dir.deleteRecursively() }
    }
    @Test fun mediaOperationsCannotInjectFiltersOrChangeType() {
        val flip = JSONObject().put("operation", "video.flip").put("axis", "horizontal")
        assertEquals("hflip", legacyPluginOperation(flip, "video", "video").getJSONArray("vf_filters").getString(0))
        assertThrows(Exception::class.java) { legacyPluginOperation(flip, "video", "audio") }
        flip.put("axis", "anything")
        assertThrows(Exception::class.java) { legacyPluginOperation(flip, "video", "video") }
        val volume = JSONObject().put("operation", "audio.volume").put("decibels", 99)
        assertThrows(Exception::class.java) { legacyPluginOperation(volume, "audio", "audio") }
        volume.put("decibels", -1).put("output", "/not/accepted")
        assertThrows(Exception::class.java) { legacyPluginOperation(volume, "audio", "audio") }
    }
    @Test fun boundMediaAnalysisHasClosedArguments() {
        val options = JSONObject().put("sample_count", 4).put("black_threshold", 0.02)
        val request = JSONObject().put("method", "media.analyze").put("id", "call.1").put("analyzer", "crop")
            .put("stream", JSONObject().put("type", "video").put("index", 0)).put("options", options)
        assertTrue(validAnalysisRequest(request))
        assertFalse(validAnalysisRequest(request, 3))
        assertFalse(validAnalysisRequest(request.put("input", "foreign")))
        request.remove("input")
        options.put("sample_count", 80)
        assertFalse(validAnalysisRequest(request))
    }
    @Test fun disablingADependencyRevokesTransitiveAccess() {
        fun installed(id: String, depends: String?): InstalledPlugin {
            val metadata = (pluginJson(demo("language-ja")) as JSONObject).put("id", id)
            if (depends != null) metadata.getJSONArray("dependencies").put(JSONObject().put("id", depends).put("version", "*"))
            val build = PluginBuild(PluginManifest(metadata, schemas), assets, null)
            return InstalledPlugin(build, enabled = true, verified = true)
        }
        val a = installed("example.a", null)
        val b = installed("example.b", a.id)
        val c = installed("example.c", b.id)
        val original = listOf(c, b, a).associateBy { it.id }
        original.checkDependencies(c)
        val next = original.changePlugin(a.id, null, true)
        assertTrue(next.values.none { it.verified || it.enabled })
        assertThrows(Exception::class.java) { next.checkDependencies(c) }
    }
    @Test fun previewAndApplicationShareTheNormalizedTheme() {
        val values = parse(demo("theme-ai")).json.pluginItems("themes").single().getJSONObject("values")
        val theme = pluginThemeSettings(values)
        assertEquals("liquidGlass", theme["themePreset"])
        assertEquals("liquidGlass", theme["cardMaterial"])
        assertEquals(0xff3870b8L, theme["themeColor"])
        assertEquals(-1L, theme["themeColor2"])
        assertEquals(false, theme["useDynamicColor"])
        val legacy = JSONObject().put("menu_style", "blur").put("card_style", "gray").put("font_weight", 3)
            .put("dark_mode", true).put("font_family", "/not-an-installed-font")
        val frosted = pluginThemeSettings(legacy)
        assertEquals("liquidGlass", frosted["themePreset"])
        assertEquals(false, frosted["mobileNavLiquidGlassEnabled"])
        assertEquals("frosted", pluginThemeSettings(JSONObject().put("theme_preset", "frosted"))["cardMaterial"])
        assertEquals("solid", frosted["cardMaterial"])
        assertEquals(20.0, frosted["glassBlur"])
        assertEquals("dark", frosted["colorMode"])
        assertEquals(3, frosted["fontWeightIndex"])
        assertFalse(frosted.containsKey("fontFamily"))
        val explicit = pluginThemeSettings(legacy.put("theme_preset", "material").put("card_material", "transparentLiquidGlass"))
        assertEquals("material", explicit["themeStyle"])
        assertEquals("material", explicit["themePreset"])
        assertFalse(explicit.containsKey("glassBlur"))
        assertEquals("transparentLiquidGlass", explicit["cardMaterial"])
        assertTrue(pluginThemeSettings(JSONObject()).isEmpty())
    }

    @Test fun explicitSurfaceSettingsWinOverPresetDefaults() {
        val theme = pluginThemeSettings(JSONObject().put("theme_preset", "liquidGlass").put("glass_blur", 25)
            .put("glass_highlight", 1.35).put("border_enabled", true).put("border_color", "#77ABCDEF")
            .put("border_width", 1.5).put("card_opacity", .75))
        assertEquals(25.0, theme["glassBlur"])
        assertEquals(1.35, theme["glassHighlight"])
        assertEquals(true, theme["borderEnabled"])
        assertEquals(0x77ABCDEFu.toLong(), theme["borderColor"])
        assertEquals(.75, theme["cardOpacity"])
        val border = pluginThemeSettings(JSONObject().put("border_width", 2))
        assertFalse(border.containsKey("themePreset"))
    }

    @Test fun themeIdsAndLocalizedLabelsAreUnambiguousAcrossHosts() {
        val json = pluginJson(demo("material-theme")) as JSONObject
        val theme = json.pluginItems("themes").first()
        theme.put("id", "invalid name")
        assertThrows(IllegalArgumentException::class.java) { PluginManifest(json, schemas) }
        theme.put("id", "jade")
        theme.put("name", JSONObject().put("zh_Hant", "青玉").put("zh-hant", "翡翠"))
        assertThrows(IllegalArgumentException::class.java) { PluginManifest(json, schemas) }
    }

    @Test fun materialThemesValidateAndKeepIndependentPreferences() {
        val pack = parse(demo("material-theme"))
        val values = pack.json.pluginItems("themes").first().getJSONObject("values")
        val old = JSONObject().put("themeStyle", "glass").put("glassBlur", 22.0).put("cardMaterial", "frosted")
            .put("useThemeColor", false).put("useDynamicColor", true)
        val applied = old.withChanges(pluginThemeSettings(values))
        assertEquals("material", applied.getString("themeStyle"))
        assertEquals("light", applied.getString("colorMode"))
        assertEquals("white", applied.getString("canvasBg"))
        val canvasOnly = pluginThemeSettings(JSONObject().put("canvas_bg", "gray"))
        assertEquals(mapOf("canvasBg" to "gray"), canvasOnly)
        assertEquals(22.0, applied.getDouble("glassBlur"), .001)
        assertEquals("frosted", applied.getString("cardMaterial"))
        assertFalse(applied.getBoolean("useDynamicColor"))
        assertEquals("glass", old.getString("themeStyle"))
        assertEquals("material", importPreferences(JSONObject().put("theme_preset", "material")).getString("themeStyle"))
        val patch = JSONObject().put("theme_color", "#FF367669")
        assertTrue(old.withChanges(pluginThemeSettings(patch)).getBoolean("useThemeColor"))
        assertTrue(old.withChanges(pluginThemeSettings(patch.put("use_dynamic_color", true))).getBoolean("useDynamicColor"))
        assertFalse(old.withChanges(pluginThemeSettings(patch.put("use_theme_color", false))).getBoolean("useThemeColor"))
        values.put("theme_preset", "unknown")
        assertThrows(IllegalArgumentException::class.java) { PluginManifest(pack.json, schemas) }
    }

    @Test fun languageSelectionUsesCanonicalTagsParentsAndSinglePassArguments() {
        val ja = parse(demo("language-ja")).json.pluginItems("language_packs").single()
        val jp = JSONObject().put("locale", "JA_jp").put("strings", JSONObject().put("navProjects", "JP"))
        val packs = mapOf("example.z" to listOf(jp), "example.a" to listOf(ja))
        val selected = pluginLanguages(packs, "plugin:example.z/ja-JP")
        assertEquals("ja-JP", pluginLocale("JA_jp"))
        assertEquals("JP", selected.translation("navProjects", "Projects"))
        assertEquals("設定", selected.translation("navSettings", "Settings"))
        assertEquals("2 個のモデル", selected.translation("aiModelCount", "Models", mapOf("n" to 2)))
        assertEquals("{n}", selected.translation("missing", "{q}", mapOf("q" to "{n}", "n" to 3)))
        assertEquals("plugin:example.z/JA_jp", selected.key)
        assertEquals(selected.key, pluginLanguages(packs, "ja_JP").key)
        assertEquals("Settings", pluginLanguages(packs, "plugin:missing.pack/ja").translation("navSettings", "Settings"))
    }

    @Test fun marketReleaseListPrefersVersionedTagsAndRejectsDuplicateReleases() {
        fun tag(name: String) = JSONObject().put("tag_name", name)
        val preferred = tag("v1.0.0")
        assertSame(preferred, pluginRelease(listOf(tag("1.0.0"), preferred), "1.0.0"))
        assertNull(pluginRelease(listOf(tag("v1.0.0").put("draft", true)), "1.0.0"))
        assertThrows(Exception::class.java) { pluginRelease(listOf(preferred, tag("v1.0.0")), "1.0.0") }
    }

    @Test fun optionalOutputMustBeDeclaredAndUnambiguous() {
        val result = JSONObject().put("output", JSONObject().put("status", "none").put("reason", "  skipped  "))
        assertEquals("skipped", pluginNoOutputReason(result, "optional"))
        assertThrows(Exception::class.java) { pluginNoOutputReason(result, "required") }
        assertThrows(Exception::class.java) { pluginNoOutputReason(result.put("operation", "media.copy"), "optional") }
        assertNull(pluginNoOutputReason(JSONObject().put("operation", "media.copy"), "optional"))
    }

    @Test fun importRejectsDuplicateNormalizedLocalizations() {
        val metadata = pluginJson(demo("language-ja")) as JSONObject
        val labels = JSONObject().put("Name", "Demo")
        metadata.getJSONObject("Basic_info").put("localizations", JSONObject().put("ja-JP", labels).put("JA_jp", labels))
        assertThrows(Exception::class.java) { PluginManifest(metadata, schemas) }
    }

    @Test fun versionAndFormUseLiveDefinitions() {
        assertTrue(PluginVersion("1.0.0-beta.10") > PluginVersion("1.0.0-beta.2"))
        assertTrue(PluginVersion("6.0.0-beta3+11").matches(">=6.0.0-beta2 <7.0.0"))
        assertFalse(PluginVersion("6.0.0-beta3").matches(">=6.0.0"))
        assertThrows(Exception::class.java) { PluginVersion("1.0.0-01") }
        val node = parse(demo("video-flip")).nodes.first()
        val fields = node.pluginItems("fields")
        assertThrows(Exception::class.java) { pluginForm(fields, JSONObject().put("axis", "other")) }
        assertThrows(Exception::class.java) { pluginForm(fields, JSONObject().put("_host", 1)) }
        assertEquals("horizontal", pluginForm(fields, JSONObject().put("axis", 1), true).getString("axis"))
    }
}
