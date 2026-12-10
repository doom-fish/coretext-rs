use crate::abi::{from_owned, Strings};
use crate::bridge;
use crate::common::{cstring, expect_handle, impl_handle, impl_thread_safe};
use crate::error::CoreTextResult;
use crate::font_descriptor::FontDescriptor;

/// Options that influence how CoreText resolves a font collection query.
#[derive(Debug, Clone, Copy, Default)]
#[repr(C)]
pub struct FontCollectionOptions {
    /// Configures the `remove_duplicates` option used by `CTFontCollection` matching APIs.
    pub remove_duplicates: bool,
    /// Configures the `include_disabled_fonts` option used by `CTFontCollection` matching APIs.
    pub include_disabled_fonts: bool,
    /// Configures the `disallow_auto_activation` option used by `CTFontCollection` matching APIs.
    pub disallow_auto_activation: bool,
}

/// An immutable `CTFontCollection` wrapper.
pub struct FontCollection {
    raw: bridge::Handle,
}

impl_handle!(FontCollection);
impl_thread_safe!(FontCollection);

impl FontCollection {
    pub fn for_family(name: &str) -> CoreTextResult<Self> {
        let name = cstring(name)?;
        let raw = unsafe { bridge::ct_font_collection_create_for_family(name.as_ptr()) };
        Ok(Self::from_raw(expect_handle(
            raw,
            "no matching font family",
        )?))
    }

    /// Wraps `CTFontCollectionCreateFromAvailableFonts`.
    pub fn available() -> CoreTextResult<Self> {
        Self::available_with_options(FontCollectionOptions::default())
    }

    /// Wraps `CTFontCollectionCreateFromAvailableFonts`.
    pub fn available_with_options(options: FontCollectionOptions) -> CoreTextResult<Self> {
        let raw = unsafe { bridge::ct_font_collection_create_available(&raw const options) };
        Ok(Self::from_raw(expect_handle(
            raw,
            "ct_font_collection_create_available returned NULL",
        )?))
    }

    /// Wraps `CTFontCollectionCreateWithFontDescriptors`.
    pub fn with_descriptors(
        descriptors: &[FontDescriptor],
        options: FontCollectionOptions,
    ) -> CoreTextResult<Self> {
        let descriptor_handles: Vec<_> = descriptors.iter().map(FontDescriptor::as_raw).collect();
        let raw = unsafe {
            bridge::ct_font_collection_create_with_descriptors(
                descriptor_handles.as_ptr(),
                isize::try_from(descriptor_handles.len()).unwrap_or(isize::MAX),
                &raw const options,
            )
        };
        Ok(Self::from_raw(expect_handle(
            raw,
            "ct_font_collection_create_with_descriptors returned NULL",
        )?))
    }

    /// Wraps `CTFontCollectionCreateCopyWithFontDescriptors`.
    pub fn copy_with_descriptors(
        &self,
        descriptors: &[FontDescriptor],
        options: FontCollectionOptions,
    ) -> CoreTextResult<Self> {
        let descriptor_handles: Vec<_> = descriptors.iter().map(FontDescriptor::as_raw).collect();
        let raw = unsafe {
            bridge::ct_font_collection_copy_with_descriptors(
                self.raw,
                descriptor_handles.as_ptr(),
                isize::try_from(descriptor_handles.len()).unwrap_or(isize::MAX),
                &raw const options,
            )
        };
        Ok(Self::from_raw(expect_handle(
            raw,
            "ct_font_collection_copy_with_descriptors returned NULL",
        )?))
    }

    /// Wraps the query-descriptor surface of `CTFontCollection` builders.
    #[must_use]
    #[cfg(target_os = "macos")]
    pub fn query_descriptors(&self) -> Vec<FontDescriptor> {
        let count = unsafe { bridge::ct_font_collection_get_query_descriptor_count(self.raw) };
        if count <= 0 {
            return Vec::new();
        }
        let mut handles = vec![std::ptr::null_mut(); usize::try_from(count).unwrap_or(0)];
        let written = unsafe {
            bridge::ct_font_collection_copy_query_descriptors(self.raw, handles.as_mut_ptr(), count)
        };
        handles.truncate(usize::try_from(written).unwrap_or(0));
        handles.into_iter().map(FontDescriptor::from_raw).collect()
    }

    /// Wraps `CTFontCollectionCreateMatchingFontDescriptors`.
    #[must_use]
    pub fn matching_descriptors(&self) -> Vec<FontDescriptor> {
        let count = unsafe { bridge::ct_font_collection_get_matching_descriptor_count(self.raw) };
        if count <= 0 {
            return Vec::new();
        }
        let mut handles = vec![std::ptr::null_mut(); usize::try_from(count).unwrap_or(0)];
        let written = unsafe {
            bridge::ct_font_collection_copy_matching_descriptors(
                self.raw,
                handles.as_mut_ptr(),
                count,
            )
        };
        handles.truncate(usize::try_from(written).unwrap_or(0));
        handles.into_iter().map(FontDescriptor::from_raw).collect()
    }

    /// Wraps `CTFontCollectionCreateMatchingFontDescriptorsForFamily`.
    pub fn matching_descriptors_for_family(
        &self,
        family_name: &str,
    ) -> CoreTextResult<Vec<FontDescriptor>> {
        let family_name = cstring(family_name)?;
        let count = unsafe {
            bridge::ct_font_collection_get_matching_descriptors_for_family_count(
                self.raw,
                family_name.as_ptr(),
            )
        };
        if count <= 0 {
            return Ok(Vec::new());
        }
        let mut handles = vec![std::ptr::null_mut(); usize::try_from(count).unwrap_or(0)];
        let written = unsafe {
            bridge::ct_font_collection_copy_matching_descriptors_for_family(
                self.raw,
                family_name.as_ptr(),
                handles.as_mut_ptr(),
                count,
            )
        };
        handles.truncate(usize::try_from(written).unwrap_or(0));
        Ok(handles.into_iter().map(FontDescriptor::from_raw).collect())
    }

    /// Wraps the exclusion-descriptor surface of `CTFontCollection` builders.
    #[must_use]
    #[cfg(target_os = "macos")]
    pub fn exclusion_descriptors(&self) -> Vec<FontDescriptor> {
        let count = unsafe { bridge::ct_font_collection_get_exclusion_descriptor_count(self.raw) };
        if count <= 0 {
            return Vec::new();
        }
        let mut handles = vec![std::ptr::null_mut(); usize::try_from(count).unwrap_or(0)];
        let written = unsafe {
            bridge::ct_font_collection_copy_exclusion_descriptors(
                self.raw,
                handles.as_mut_ptr(),
                count,
            )
        };
        handles.truncate(usize::try_from(written).unwrap_or(0));
        handles.into_iter().map(FontDescriptor::from_raw).collect()
    }

    /// Wraps `CTFontCollectionCopyFontAttribute`.
    pub fn font_attribute(&self, attr: &str) -> CoreTextResult<crate::AttributeValue> {
        let attr = cstring(attr)?;
        unsafe {
            from_owned(bridge::ct_font_collection_copy_font_attribute(
                self.raw,
                attr.as_ptr(),
            ))
        }
    }

    /// Wraps `CTFontCollectionCopyFontAttributes`.
    pub fn font_attributes(&self, attrs: &[&str]) -> CoreTextResult<crate::AttributeValue> {
        let attrs = Strings::new(attrs.iter().copied());
        unsafe {
            from_owned(bridge::ct_font_collection_copy_font_attributes(
                self.raw,
                attrs.as_raw(),
            ))
        }
    }

    /// Wraps `CTFontCollectionCreateMatchingFontDescriptorsWithOptions`.
    #[must_use]
    pub fn matching_descriptors_with_options(
        &self,
        options: FontCollectionOptions,
    ) -> Vec<FontDescriptor> {
        let count = unsafe {
            bridge::ct_font_collection_matching_with_options_count(self.raw, &raw const options)
        };
        if count <= 0 {
            return Vec::new();
        }
        let mut handles = vec![std::ptr::null_mut(); usize::try_from(count).unwrap_or(0)];
        let written = unsafe {
            bridge::ct_font_collection_copy_matching_with_options(
                self.raw,
                &raw const options,
                handles.as_mut_ptr(),
                count,
            )
        };
        handles.truncate(usize::try_from(written).unwrap_or(0));
        handles.into_iter().map(FontDescriptor::from_raw).collect()
    }

    /// Wraps `CTFontCollectionCreateMutableCopy`.
    #[cfg(target_os = "macos")]
    pub fn mutable_copy(&self) -> CoreTextResult<MutableFontCollection> {
        let raw = unsafe { bridge::ct_font_collection_create_mutable_copy(self.raw) };
        Ok(MutableFontCollection::from_raw(expect_handle(
            raw,
            "ct_font_collection_create_mutable_copy returned NULL",
        )?))
    }
}

/// A mutable `CTFontCollection` wrapper.
#[cfg(target_os = "macos")]
pub struct MutableFontCollection {
    raw: bridge::Handle,
}

#[cfg(target_os = "macos")]
unsafe impl Send for MutableFontCollection {}
#[cfg(target_os = "macos")]
unsafe impl Sync for MutableFontCollection {}

#[cfg(target_os = "macos")]
impl MutableFontCollection {
    const fn from_raw(raw: bridge::Handle) -> Self {
        Self { raw }
    }

    /// Returns the underlying opaque bridge handle.
    #[inline]
    pub fn as_raw(&self) -> bridge::Handle {
        self.raw
    }

    /// Wraps `CTFontCollectionSetExclusionDescriptors`.
    pub fn set_exclusion_descriptors(&mut self, descriptors: &[FontDescriptor]) {
        let handles: Vec<_> = descriptors.iter().map(FontDescriptor::as_raw).collect();
        unsafe {
            bridge::ct_font_collection_set_exclusion_descriptors(
                self.raw,
                handles.as_ptr(),
                isize::try_from(handles.len()).unwrap_or(isize::MAX),
            );
        }
    }

    /// Wraps `CTFontCollectionSetQueryDescriptors`.
    pub fn set_query_descriptors(&mut self, descriptors: &[FontDescriptor]) {
        let handles: Vec<_> = descriptors.iter().map(FontDescriptor::as_raw).collect();
        unsafe {
            bridge::ct_font_collection_set_query_descriptors(
                self.raw,
                handles.as_ptr(),
                isize::try_from(handles.len()).unwrap_or(isize::MAX),
            );
        }
    }

    /// Copies the current state into an immutable `CTFontCollection`.
    #[must_use]
    pub fn as_font_collection(&self) -> FontCollection {
        FontCollection::from_raw(unsafe {
            bridge::ct_font_collection_copy_with_descriptors(
                self.raw,
                std::ptr::null(),
                0,
                std::ptr::null(),
            )
        })
    }

    #[must_use]
    pub fn into_font_collection(self) -> FontCollection {
        let raw = self.raw;
        std::mem::forget(self);
        FontCollection::from_raw(raw)
    }
}

#[cfg(target_os = "macos")]
impl Clone for MutableFontCollection {
    fn clone(&self) -> Self {
        Self::from_raw(unsafe { bridge::ct_font_collection_create_mutable_copy(self.raw) })
    }
}

#[cfg(target_os = "macos")]
impl Drop for MutableFontCollection {
    fn drop(&mut self) {
        if !self.raw.is_null() {
            unsafe { bridge::ct_release(self.raw) };
        }
    }
}

/// Wraps `CTFontCollectionGetTypeID`.
#[must_use]
pub fn font_collection_type_id() -> u64 {
    unsafe { bridge::ct_font_collection_get_type_id() }
}
