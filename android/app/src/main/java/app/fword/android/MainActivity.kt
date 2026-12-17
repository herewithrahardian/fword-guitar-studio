package app.fword.android

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.sp
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId

class MainActivity : ComponentActivity() {
    internal val vm: AppViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { FWordTheme { AppRoot(vm) } }
    }

    override fun onStop() {
        super.onStop()
        vm.playback.pause()
        vm.recorder.stop()
    }
}

@Composable
fun AppRoot(vm: AppViewModel) {
    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(vm.message) { vm.message?.let { snackbar.showSnackbar(it); vm.message = null } }
    // A message belongs to the screen it came from: switching tabs clears it so it never covers that tab's buttons.
    LaunchedEffect(vm.tab) { snackbar.currentSnackbarData?.dismiss() }
    Scaffold(
        // Test tags double as resource ids so the release build can be driven with UiAutomator in CI.
        modifier = Modifier.semantics { testTagsAsResourceId = true },
        containerColor = FColors.background,
        snackbarHost = { SnackbarHost(snackbar) },
        bottomBar = {
            NavigationBar(containerColor = FColors.surface) {
                listOf(
                    Triple(AppTab.HOME, "Home", Icons.Filled.Home), Triple(AppTab.GENERATE, "Generate", Icons.Filled.AutoAwesome),
                    Triple(AppTab.STUDIO, "Studio", Icons.Filled.MusicNote), Triple(AppTab.LIBRARY, "Library", Icons.Filled.LibraryMusic),
                    Triple(AppTab.SETTINGS, "Settings", Icons.Filled.Settings),
                ).forEach { (tab, label, icon) ->
                    NavigationBarItem(selected = vm.tab == tab, onClick = { if (tab == AppTab.HOME && vm.tab == AppTab.HOME) vm.chordFinderOpen = false; vm.tab = tab }, icon = { Icon(icon, null) }, label = { Text(label, maxLines = 1, softWrap = false, fontSize = 11.sp) },
                        modifier = Modifier.testTag("tab_$label"),
                        colors = NavigationBarItemDefaults.colors(selectedIconColor = FColors.accent, selectedTextColor = FColors.accent, indicatorColor = FColors.accentSoft,
                            unselectedIconColor = FColors.textSecondary, unselectedTextColor = FColors.textSecondary))
                }
            }
        },
    ) { padding ->
        Box(Modifier.fillMaxSize().padding(padding)) {
            when (vm.tab) {
                AppTab.HOME -> if (vm.chordFinderOpen) ChordFinderScreen(vm) else HomeScreen(vm)
                AppTab.GENERATE -> GenerateScreen(vm)
                AppTab.STUDIO -> StudioScreen(vm)
                AppTab.LIBRARY -> LibraryScreen(vm)
                AppTab.SETTINGS -> SettingsScreen(vm)
            }
            SheetImportDialogs(vm)
        }
    }
}
