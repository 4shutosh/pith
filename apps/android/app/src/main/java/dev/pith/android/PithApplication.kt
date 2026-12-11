package dev.pith.android

import android.app.Application
import dev.pith.android.data.NetworkMonitor
import dev.pith.android.data.PithRepository
import dev.pith.android.data.SyncKeyStore
import java.io.File

class PithApplication : Application() {
    lateinit var keyStore: SyncKeyStore
        private set
    lateinit var repository: PithRepository
        private set
    lateinit var networkMonitor: NetworkMonitor
        private set

    override fun onCreate() {
        super.onCreate()
        keyStore = SyncKeyStore(this)
        networkMonitor = NetworkMonitor(this)
        val dbFile = File(filesDir, "pith.db")
        repository = PithRepository(dbFile.absolutePath, keyStore)
    }
}
