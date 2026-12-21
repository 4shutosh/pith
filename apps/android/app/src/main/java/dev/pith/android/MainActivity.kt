package dev.pith.android

import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import dev.pith.android.ui.components.TreeShortcuts
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import dev.pith.android.theme.PithTheme
import dev.pith.android.theme.ThemeMode
import dev.pith.android.ui.PithApp
import dev.pith.android.viewmodel.PithViewModel
import dev.pith.android.viewmodel.PithViewModelFactory

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()

        val app = application as PithApplication
        val factory = PithViewModelFactory(app.repository, app.keyStore, app.networkMonitor, app.treeStore)

        val shortcutTreeId = intent?.getStringExtra(TreeShortcuts.EXTRA_TREE_ID)

        setContent {
            val viewModel: PithViewModel = viewModel(factory = factory)
            val uiState by viewModel.uiState.collectAsStateWithLifecycle()
            var isShortcutHandled by rememberSaveable { mutableStateOf(false) }
            LaunchedEffect(shortcutTreeId) {
                if (shortcutTreeId != null && !isShortcutHandled) {
                    isShortcutHandled = true
                    viewModel.switchTree(shortcutTreeId)
                }
            }
            LaunchedEffect(uiState.trees) {
                TreeShortcuts.publish(applicationContext, uiState.trees)
            }
            val systemDark = isSystemInDarkTheme()
            val isDark = when (uiState.preferences.themeMode) {
                ThemeMode.SYSTEM -> systemDark
                ThemeMode.LIGHT -> false
                ThemeMode.DARK -> true
            }

            LaunchedEffect(isDark) {
                enableEdgeToEdge(
                    statusBarStyle = if (isDark) {
                        SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
                    } else {
                        SystemBarStyle.light(
                            android.graphics.Color.TRANSPARENT,
                            android.graphics.Color.TRANSPARENT
                        )
                    },
                    navigationBarStyle = if (isDark) {
                        SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
                    } else {
                        SystemBarStyle.light(
                            android.graphics.Color.TRANSPARENT,
                            android.graphics.Color.TRANSPARENT
                        )
                    }
                )
            }

            PithTheme(
                themeMode = uiState.preferences.themeMode,
                surfaceStyle = uiState.preferences.surfaceStyle,
                accent = uiState.preferences.accent,
                matchWallpaper = uiState.preferences.matchWallpaper
            ) {
                PithApp(viewModel = viewModel)
            }
        }
    }
}
