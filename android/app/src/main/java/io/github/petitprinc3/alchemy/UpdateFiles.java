package io.github.petitprinc3.alchemy;

import androidx.core.content.FileProvider;

/**
 * Lets the installer of Android read a new version of the app, and nothing else. A class of its
 * own, as two providers cannot have the same name: plugins have theirs.
 */
public final class UpdateFiles extends FileProvider {
}
