package io.uaena.cliplink.ui

/**
 * What the clear-all dialog says. A delete goes to every paired device that has the new version
 * (see SyncManager.broadcastDelete); one with an older ClipLink does not hear of it and keeps its copy.
 */
internal object DeleteWording {
    const val CLEAR_BODY = "Removes it here and on your paired devices. This can't be undone."
}
