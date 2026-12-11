/*
 * Copyright (c) 2020 Microsoft Corporation
 *
 * Licensed under the MIT License: https://github.com/microsoft/fluentui-system-icons/blob/main/LICENSE
 */

// ic_fluent_folder_24_regular from microsoft/fluentui-system-icons, the path unchanged. See
// io.uaena.cliplink.ui.icons.Icons.Fluent for why.
package io.uaena.cliplink.ui.icons.fluent

import androidx.compose.ui.graphics.vector.ImageVector
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.fluentIcon

public val Icons.Fluent.Folder: ImageVector
    get() {
        if (_folder != null) {
            return _folder!!
        }
        _folder = fluentIcon(
            name = "Fluent.Folder",
            pathData = "M3.5 6.25V8H8.12868C8.32759 8 8.51836 7.92098 8.65901 7.78033L10.1893 6.25L8.65901 4.71967C8.51836 4.57902 8.32759 4.5 8.12868 4.5H5.25C4.2835 4.5 3.5 5.2835 3.5 6.25ZM2 6.25C2 4.45507 3.45507 3 5.25 3H8.12868C8.72542 3 9.29771 3.23705 9.71967 3.65901L11.5607 5.5H18.75C20.5449 5.5 22 6.95507 22 8.75V17.75C22 19.5449 20.5449 21 18.75 21H5.25C3.45507 21 2 19.5449 2 17.75V6.25ZM3.5 9.5V17.75C3.5 18.7165 4.2835 19.5 5.25 19.5H18.75C19.7165 19.5 20.5 18.7165 20.5 17.75V8.75C20.5 7.7835 19.7165 7 18.75 7H11.5607L9.71967 8.84099C9.29771 9.26295 8.72542 9.5 8.12868 9.5H3.5Z",
        )
        return _folder!!
    }

private var _folder: ImageVector? = null
