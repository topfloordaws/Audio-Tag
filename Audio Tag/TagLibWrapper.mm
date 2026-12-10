//
//  TagLibWrapper.mm
//  Audio Tag
//
//  Tag reading/writing via TagLib. MP3: ID3v2.3 only (TLTagMP3 / TLReadAllTags).
//  M4A and WAV: TagLib's format-independent property interface (TLWriteTags / TLReadTags).
//
//  Semantics when calling TLTagMP3():
//   - title/artist/album/albumArtist/genre/comment:
//       * NULL  -> leave unchanged
//       * ""    -> clear field
//   - track:
//       * < 0   -> leave unchanged
//       * == 0  -> clear
//       * > 0   -> set to that number
//   - artwork:
//       * coverData && coverDataSize > 0 && coverMimeType -> replace artwork
//       * otherwise, clearArtwork == YES -> remove all artwork
//       * otherwise -> leave artwork unchanged
//

#import "TagLibWrapper.h"

#import <mpegfile.h>
#import <id3v2tag.h>

// ID3v2 frame headers
#import <attachedpictureframe.h>
#import <textidentificationframe.h>
#import <commentsframe.h>

#import <fileref.h>
#import <tpropertymap.h>
#import <tvariant.h>
#import <wavfile.h>
#import <infotag.h>
#import <mutex>

using namespace TagLib;

@implementation AudioTags
@end

// --- helpers ---

static NSString *toNSString(const String &s) {
    std::string utf8 = s.to8Bit(true);
    return [NSString stringWithUTF8String:utf8.c_str()] ?: @"";
}

static void setTextFrame(ID3v2::Tag *tag, const char *fid, const String &value) {
    tag->removeFrames(fid);
    ID3v2::TextIdentificationFrame *frame = new ID3v2::TextIdentificationFrame(fid, String::UTF8);
    frame->setText(value);
    tag->addFrame(frame);
}

/// NULL: leave unchanged; "": remove the frame; otherwise replace it.
static void applyText(ID3v2::Tag *tag, const char *fid, const char *value) {
    if (!value) return;
    if (value[0] == '\0') tag->removeFrames(fid);
    else setTextFrame(tag, fid, String(value, String::UTF8));
}

/// < 0: leave unchanged; 0: remove the frame; otherwise replace it.
static void applyNumber(ID3v2::Tag *tag, const char *fid, int value) {
    if (value < 0) return;
    if (value == 0) tag->removeFrames(fid);
    else setTextFrame(tag, fid, String::number(value));
}

// --- PUBLIC API ---

BOOL TLTagMP3(
    const char *filePath,
    const char *title,
    const char *artist,
    const char *album,
    const char *albumArtist,
    int         track,
    const char *genre,
    int         year,
    const char *comment,
    const void *coverData,
    int         coverDataSize,
    const char *coverMimeType,
    BOOL        clearArtwork
) {
    MPEG::File file(filePath);
    if (!file.isValid()) return NO;

    ID3v2::Tag *v2 = file.ID3v2Tag(true);

    applyText(v2, "TIT2", title);
    applyText(v2, "TPE1", artist);
    applyText(v2, "TALB", album);
    applyText(v2, "TPE2", albumArtist);
    applyText(v2, "TCON", genre);
    applyNumber(v2, "TRCK", track);
    // Year as TDRC (ID3v2.4) and TYER (ID3v2.3) for compatibility.
    applyNumber(v2, "TDRC", year);
    applyNumber(v2, "TYER", year);

    // Comment (COMM) — default ENG / empty description.
    // Only the user-facing comment (empty description) is replaced; described COMM frames
    // written by other apps (e.g. iTunNORM, iTunSMPB gapless info) are kept.
    if (comment) {
        ID3v2::FrameList existing = v2->frameList("COMM");
        for (ID3v2::Frame *f : existing) {
            if (static_cast<ID3v2::CommentsFrame *>(f)->description().isEmpty()) {
                v2->removeFrame(f);
            }
        }
        if (comment[0] != '\0') {
            ID3v2::CommentsFrame *cf = new ID3v2::CommentsFrame(String::UTF8);
            cf->setLanguage("eng");
            cf->setText(String(comment, String::UTF8));
            v2->addFrame(cf);
        }
    }

    // Artwork (APIC)
    if (coverData && coverDataSize > 0 && coverMimeType) {
        v2->removeFrames("APIC");
        ID3v2::AttachedPictureFrame *pic = new ID3v2::AttachedPictureFrame();
        pic->setMimeType(String(coverMimeType, String::UTF8));
        pic->setType(ID3v2::AttachedPictureFrame::FrontCover);
        pic->setPicture(ByteVector(static_cast<const char *>(coverData), coverDataSize));
        v2->addFrame(pic);
    } else if (clearArtwork) {
        v2->removeFrames("APIC");
    }

    // ID3v2.3 only: strip ID3v1 and APE tags.
    return file.save(MPEG::File::ID3v2, MPEG::File::StripOthers, ID3v2::v3) ? YES : NO;
}

// ---------- READER (ID3v2 only) ----------

AudioTags *TLReadAllTags(const char *path) {
    AudioTags *tags = [[AudioTags alloc] init];
    tags.title = tags.artist = tags.album = tags.albumArtist = tags.genre = tags.comment = @"";

    MPEG::File file(path);
    ID3v2::Tag *tag = file.isValid() ? file.ID3v2Tag(false) : nullptr;
    if (!tag) return tags;

    tags.title = toNSString(tag->title());
    tags.artist = toNSString(tag->artist());
    tags.album = toNSString(tag->album());
    tags.genre = toNSString(tag->genre());
    tags.track = tag->track();
    tags.year = tag->year();

    ID3v2::FrameList tpe2 = tag->frameList("TPE2");
    if (!tpe2.isEmpty()) tags.albumArtist = toNSString(tpe2.front()->toString());

    // User-facing comment = the COMM frame with an empty description (matches the writer).
    for (ID3v2::Frame *f : tag->frameList("COMM")) {
        ID3v2::CommentsFrame *cf = static_cast<ID3v2::CommentsFrame *>(f);
        if (cf->description().isEmpty()) {
            tags.comment = toNSString(cf->text());
            break;
        }
    }
    return tags;
}

// ---------- M4A / WAV (format-independent properties) ----------

static const char *const kPicture = "PICTURE";

// TagLib's MP4 and RIFF INFO code fills shared lookup tables on first use, which isn't thread-safe,
// so the FileRef-based functions below run one at a time. (The MP3 functions above don't use them
// and stay parallel.)
static std::mutex fileRefMutex;

/// A WAV keeps tags in both an ID3v2 chunk and a RIFF INFO chunk, and TagLib's FileRef returns only the
/// first non-empty one. Merge them (ID3v2 wins) so fields that exist only in INFO aren't lost on save.
static PropertyMap readProperties(FileRef &file) {
    if (auto *wav = dynamic_cast<RIFF::WAV::File *>(file.file())) {
        PropertyMap merged = wav->InfoTag()->properties();
        for (const auto &[key, values] : wav->ID3v2Tag()->properties()) merged.replace(key, values);
        return merged;
    }
    return file.properties();
}

static NSString *firstValue(const PropertyMap &props, const char *key) {
    PropertyMap::ConstIterator it = props.find(key);
    return (it == props.end() || it->second.isEmpty()) ? @"" : toNSString(it->second.front());
}

AudioTags *TLReadTags(const char *path) {
    AudioTags *tags = [[AudioTags alloc] init];
    tags.title = tags.artist = tags.album = tags.albumArtist = tags.genre = tags.comment = @"";

    std::lock_guard<std::mutex> lock(fileRefMutex);
    FileRef file(path, false);
    if (file.isNull()) return tags;
    PropertyMap props = readProperties(file);

    tags.title = firstValue(props, "TITLE");
    tags.artist = firstValue(props, "ARTIST");
    tags.album = firstValue(props, "ALBUM");
    tags.albumArtist = firstValue(props, "ALBUMARTIST");
    tags.genre = firstValue(props, "GENRE");
    tags.comment = firstValue(props, "COMMENT");
    // "3/12" -> 3, "2024-05-01" -> 2024 (leading digits).
    tags.track = [firstValue(props, "TRACKNUMBER") integerValue];
    tags.year = [firstValue(props, "DATE") integerValue];
    return tags;
}

BOOL TLWriteTags(
    const char *path,
    const char *title,
    const char *artist,
    const char *album,
    const char *albumArtist,
    const char *track,
    const char *genre,
    const char *year,
    const char *comment,
    const void *coverData,
    int         coverDataSize,
    const char *coverMimeType,
    BOOL        clearArtwork
) {
    std::lock_guard<std::mutex> lock(fileRefMutex);
    FileRef file(path, false);
    if (file.isNull()) return NO;

    // Applies only the given fields to a property map; everything else in it is kept as-is.
    auto applyChanges = [&](PropertyMap props) {
        auto apply = [&props](const char *key, const char *value) {
            if (!value) return;
            if (value[0] == '\0') props.erase(key);
            else props.replace(key, StringList(String(value, String::UTF8)));
        };
        apply("TITLE", title);
        apply("ARTIST", artist);
        apply("ALBUM", album);
        apply("ALBUMARTIST", albumArtist);
        apply("TRACKNUMBER", track);
        apply("GENRE", genre);
        apply("DATE", year);
        apply("COMMENT", comment);
        return props;
    };
    if (auto *wav = dynamic_cast<RIFF::WAV::File *>(file.file())) {
        // Update each of a WAV's two tags on its own, so a field changed in one isn't copied over a
        // different value the other tag holds for an untouched field.
        wav->ID3v2Tag()->setProperties(applyChanges(wav->ID3v2Tag()->properties()));
        wav->InfoTag()->setProperties(applyChanges(wav->InfoTag()->properties()));
    } else {
        file.setProperties(applyChanges(file.properties()));
    }

    if (coverData && coverDataSize > 0 && coverMimeType) {
        VariantMap picture;
        picture["data"] = ByteVector(static_cast<const char *>(coverData), coverDataSize);
        picture["mimeType"] = String(coverMimeType, String::UTF8);
        picture["pictureType"] = String("Front Cover");
        picture["description"] = String();
        file.setComplexProperties(kPicture, List<VariantMap>({picture}));
    } else if (clearArtwork) {
        file.setComplexProperties(kPicture, List<VariantMap>());
    }

    return file.save() ? YES : NO;
}

NSData *TLReadArtwork(const char *path) {
    std::lock_guard<std::mutex> lock(fileRefMutex);
    FileRef file(path, false);
    if (file.isNull()) return nil;
    List<VariantMap> pictures = file.complexProperties(kPicture);
    if (pictures.isEmpty()) return nil;

    // Prefer the front cover; otherwise the first picture.
    VariantMap chosen = pictures.front();
    for (const VariantMap &p : pictures) {
        if (p.value("pictureType").toString() == "Front Cover") { chosen = p; break; }
    }
    ByteVector data = chosen.value("data").toByteVector();
    return data.isEmpty() ? nil : [NSData dataWithBytes:data.data() length:data.size()];
}

int TLAudioLengthMs(const char *path) {
    std::lock_guard<std::mutex> lock(fileRefMutex);
    FileRef file(path, true, AudioProperties::Accurate);
    if (file.isNull() || !file.audioProperties()) return -1;
    return file.audioProperties()->lengthInMilliseconds();
}

