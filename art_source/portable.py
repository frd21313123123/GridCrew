"""Use project-relative references throughout the editable Blender files."""
from pathlib import Path

import bpy


def prepare_scene():
    # Blender stores fixed-size strings. A shorter path alone leaves bytes
    # of the old one after the terminating NUL, including the home folder.
    padding = '/' * 1000
    for screen in bpy.data.screens:
        for area in screen.areas:
            for space in area.spaces:
                if space.type == 'FILE_BROWSER' and space.params:
                    space.params.directory = padding.encode()
                    space.params.directory = b'//'
    for image in bpy.data.images:
        if not image.packed_files:
            continue
        filename = Path(image.filepath_raw.replace(chr(92), '/')).name
        image.filepath_raw = padding
        image.filepath_raw = '//../client/art/gridcrew/' + filename
        for item in image.packed_files:
            item.filepath = padding
            item.filepath = image.filepath_raw
    for scene in bpy.data.scenes:
        scene.render.use_stamp_filename = False
