//
//  TagLibWrapper.h
//  Audio Tag
//
//  Created by Dawson Pham on 7/11/25.
//

#import <Foundation/Foundation.h>

// Unified payload to bridge C++ memory safely into Swift
@interface AudioTags : NSObject
@property (nonatomic, copy) NSString * _Nonnull title;
@property (nonatomic, copy) NSString * _Nonnull artist;
@property (nonatomic, copy) NSString * _Nonnull album;
@property (nonatomic, copy) NSString * _Nonnull albumArtist;
@property (nonatomic, assign) NSInteger track;
@property (nonatomic, copy) NSString * _Nonnull genre;
@property (nonatomic, assign) NSInteger year;
@property (nonatomic, copy) NSString * _Nonnull comment;
@end

#ifdef __cplusplus
extern "C" {
#endif

BOOL TLTagMP3(
    const char * _Nonnull path,
    const char * _Nullable title,
    const char * _Nullable artist,
    const char * _Nullable album,
    const char * _Nullable albumArtist,
    int         track,
    const char * _Nullable genre,
    int         year,
    const char * _Nullable comment,
    const void * _Nullable coverData,
    int         coverDataLength,
    const char * _Nullable coverMime,
    BOOL        clearArtwork
);

// Reads an MP3's ID3v2 tag.
AudioTags * _Nonnull TLReadAllTags(const char * _Nonnull path);

// Reads tags from an M4A or WAV file (any format TagLib supports).
AudioTags * _Nonnull TLReadTags(const char * _Nonnull path);

// Writes tags to an M4A or WAV file, in place. Text fields (including track and year, e.g. "3/12",
// "2024"): NULL leaves unchanged, "" clears. Artwork: same rules as TLTagMP3.
BOOL TLWriteTags(
    const char * _Nonnull path,
    const char * _Nullable title,
    const char * _Nullable artist,
    const char * _Nullable album,
    const char * _Nullable albumArtist,
    const char * _Nullable track,
    const char * _Nullable genre,
    const char * _Nullable year,
    const char * _Nullable comment,
    const void * _Nullable coverData,
    int         coverDataLength,
    const char * _Nullable coverMime,
    BOOL        clearArtwork
);

// The file's front cover (or first picture), or nil. Works for MP3, M4A and WAV.
NSData * _Nullable TLReadArtwork(const char * _Nonnull path);

// The audio length in milliseconds, or -1 if the file can't be parsed. Used to check a rewritten file.
int TLAudioLengthMs(const char * _Nonnull path);

#ifdef __cplusplus
}
#endif
