package dev.pith.android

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
        val factory = PithViewModelFactory(app.repository, app.keyStore, app.networkMonitor)

        setContent {
            val viewModel: PithViewModel = viewModel(factory = factory)
            LaunchedEffect(Unit) {
                if (intent.getBooleanExtra("sync_disconnect", false)) {
                    viewModel.disconnectSync()
                } else {
                    val url = intent.getStringExtra("sync_url")
                    val key = intent.getStringExtra("sync_key")
                    if (!url.isNullOrBlank() && !key.isNullOrBlank()) {
                        val token = intent.getStringExtra("sync_token").orEmpty()
                        val graphId = intent.getStringExtra("sync_graph_id")
                        viewModel.configureSync(url, token, key, graphId)
                    }
                }
            }
            val uiState by viewModel.uiState.collectAsStateWithLifecycle()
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
                accent = uiState.preferences.accent
            ) {
                PithApp(viewModel = viewModel)
            }
        }
    }
}
