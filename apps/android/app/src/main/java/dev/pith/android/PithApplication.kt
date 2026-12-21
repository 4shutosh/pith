package dev.pith.android

import android.app.Application
import dev.pith.android.data.NetworkMonitor
import dev.pith.android.data.PithRepository
import dev.pith.android.data.SyncKeyStore
import dev.pith.android.data.TreeStore

class PithApplication : Application() {
    lateinit var keyStore: SyncKeyStore
        private set
    lateinit var repository: PithRepository
        private set
    lateinit var networkMonitor: NetworkMonitor
        private set
    lateinit var treeStore: TreeStore
        private set

    override fun onCreate() {
        super.onCreate()
        keyStore = SyncKeyStore(this)
        networkMonitor = NetworkMonitor(this)
        treeStore = TreeStore(this)
        val trees = treeStore.load()
        keyStore.treeId = trees.active.id
        repository = PithRepository(treeStore.databaseFile(trees.active).absolutePath, keyStore)
    }
}
