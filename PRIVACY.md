# Pythilo privacy

Pythilo has no account, analytics or advertising. Projects stay on your device.

Courses, Lab topics, Python package packs and optional training data download from
pythilo.com only after an explicit Download action. Creating, opening or running
a project never downloads anything. Optional pretrained BERT weights come from
Hugging Face and its model-delivery CDN. Those services receive ordinary resource requests and connection
information, including your IP address; your project code, lesson drafts, progress
and training results are not uploaded. Installed content works offline.

The app also contacts services when you use `pip install`, npm, Git over HTTPS,
shared rooms, or network access in your own code.

Packages searches a local list of names as you type. To preview a result or
show its versions, Pythilo requests the package name from pypi.org. An exact
lookup sends the name you select. Your project files and the contents of
your requirements file are not sent for suggestions.

When you share a project with an AI client, the client connects directly to this
device over your local network with a token that ends when you stop sharing. It
sees that one project, and only does what you allow on the sharing screen. What
that client then does with the project is governed by its own provider's terms.

Git tokens are kept in the Keychain, on this device only.

## Scripts and iOS

The iOS automation catalog stores favorite project IDs on this device.
Photo previews process the image you select on the device. Pythilo removes
the temporary input copies when the preview ends. QR links are shown as
text and never opened automatically. Copy, Share and Save to Files require
an explicit action. The built-in resize example leaves GPS tags out of
the new JPEG and preserves the original.

When you configure a Shortcuts action, Shortcuts can show your project names
and receives the text or files your script returns. Input files are copied
temporarily and removed at the end of the run. A script link includes the
project, path and any arguments in plain text.

Local scripts can request the clipboard, speech, motion and notification
services. System pickers share the documents, photos and contact you select
with that script. Pythilo asks before giving a script access to your location,
Reminders or its project's stored passwords. Location and motion updates end
with the run. A notification may remain visible after the script exits.
Reminder data follows the settings of your chosen Reminders account.

Script passwords are stored in a separate Keychain namespace for each project
on this device. They are available only when the device is unlocked. Use
`keychain.delete_password` to remove an item before deleting a project.
Pythilo does not upload this information. Scripts that you run can write
files and contact external services, so review them before allowing access.
