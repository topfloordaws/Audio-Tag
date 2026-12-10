//
//  TagLibWrapper.mm
//  Audio Tag
//
//  MP3 tag reading/writing via TagLib. Writes ID3v2.3 only and supports clearing fields.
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
