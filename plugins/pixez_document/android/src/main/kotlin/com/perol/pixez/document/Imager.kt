/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT ANY
 * WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */

package com.perol.pixez.document

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import java.io.File

fun Context.save(byteArray: ByteArray, name: String): String? {
    if (true || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
        val dirFile = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "pixez")
        if (!dirFile.exists())
            dirFile.mkdirs()
        val targetFile = File(dirFile.absolutePath + "/" + name)
        val parentFile = targetFile.parentFile
        if (parentFile != null && !parentFile.exists())
            parentFile.mkdirs();
        targetFile.writeBytesOrDelete(byteArray)
        return targetFile.absolutePath
    }
    val values = ContentValues();
    val displayName = name.split("/").last()
    values.put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
    values.put(MediaStore.MediaColumns.MIME_TYPE, MimeTypeMap.getSingleton().getMimeTypeFromExtension(displayName))

    val path = if (name.contains("/")) {
        "${Environment.DIRECTORY_PICTURES}/pixez/${name.split("/").first()}"
    } else {
        "${Environment.DIRECTORY_PICTURES}/pixez"
    }
    values.put(MediaStore.MediaColumns.RELATIVE_PATH, path);
    var uri: Uri? = null
    try {
        uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
        contentResolver.openOutputStream(uri!!)?.use {
            it.write(byteArray)
            it.flush()
        }
    } catch (e: Exception) {
        if (uri != null) {
            contentResolver.delete(uri, null, null);
        }
    }
    return null
}

/**
 * For an existing destination, stage a sibling first. Never truncate or
 * unlink the old image on write failure or if replacement is unsupported.
 */
fun File.writeBytesOrDelete(bytes: ByteArray) {
    val fresh = createNewFile()
    val output = if (fresh) this else File.createTempFile(".pixez-", ".part", parentFile)
    try {
        output.outputStream().use { it.write(bytes) }
        if (!fresh && !output.renameTo(this)) {
            throw java.io.IOException("Could not replace saved image")
        }
    } catch (e: Throwable) {
        output.delete()
        throw e
    }
}

fun Context.exist(name: String): Boolean {
    if (true || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
        //what the hell
        val dirFile = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "pixez")
        if (!dirFile.exists())
            dirFile.mkdirs()
        val targetFile = File(dirFile.absolutePath + "/" + name)
        return targetFile.exists()
    }
    val projection = arrayOf(
            MediaStore.Images.Media._ID,
    )
    val path = if (name.contains("/")) {
        "${Environment.DIRECTORY_PICTURES}/pixez/${name.split("/").first()}"
    } else {
        "${Environment.DIRECTORY_PICTURES}/pixez"
    }
    //想不到吧？居然是这样写？
    //咕噜咕噜，这不翻源码写的出来？
    val selection = "${MediaStore.Images.Media.RELATIVE_PATH} LIKE ? AND ${MediaStore.Images.Media.DISPLAY_NAME} = ?"
    val selectionArgs = arrayOf(
            "%${path}%",
            name.split("/").last(),
    )
    val sortOrder = "${MediaStore.Images.Media.DISPLAY_NAME} ASC"
    val query = contentResolver.query(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            projection,
            selection,
            selectionArgs,
            sortOrder
    )
    query?.use { cursor ->
        while (cursor.moveToNext()) {
            return true
        }
    }
    return false
}
