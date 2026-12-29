package main

import (
	"bytes"
	"image"
	"image/color"
	"image/jpeg"
	"math/rand"
	"testing"
)

func TestTheSmallCopyFitsAndIsTheSamePicture(t *testing.T) {
	// Noise is the hardest thing to make small. The left half is dark and the right half light.
	m := image.NewRGBA(image.Rect(0, 0, 3024, 4032))
	noise := rand.New(rand.NewSource(1))
	for i := 0; i < len(m.Pix); i += 4 {
		base := 20
		if i/4%3024 >= 1512 {
			base = 160
		}
		for c := range 3 {
			m.Pix[i+c] = uint8(base + noise.Intn(80))
		}
		m.Pix[i+3] = 255
	}
	var big bytes.Buffer
	if err := jpeg.Encode(&big, m, &jpeg.Options{Quality: 90}); err != nil {
		t.Fatal(err)
	}
	small, err := smallCopy(big.Bytes())
	if err != nil {
		t.Fatal(err)
	}
	got, err := jpeg.Decode(bytes.NewReader(small))
	if err != nil {
		t.Fatal(err)
	}
	w, h := got.Bounds().Dx(), got.Bounds().Dy()
	if len(small) > smallBytes || h > smallSide || w*4032/h < 3000 || w*4032/h > 3040 {
		t.Errorf("%d bytes, %d by %d", len(small), w, h)
	}
	grey := func(x int) uint8 { return color.GrayModel.Convert(got.At(x, h/2)).(color.Gray).Y }
	if grey(w/4) > 90 || grey(w*3/4) < 170 {
		t.Error("the halves are", grey(w/4), grey(w*3/4))
	}
	little := image.NewRGBA(image.Rect(0, 0, 40, 30))
	if shrink(little, smallSide) != image.Image(little) {
		t.Error("a picture that is small already was changed")
	}
}
