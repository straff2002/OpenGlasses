package main

import (
	"bytes"
	"image"
	"image/color"
	"image/jpeg"
)

// Claude's desktop app refuses a tool's answer over about a megabyte, counted after the picture is
// written as text, so it is given a smaller copy. The side is the largest Claude looks at anyway.
const (
	smallSide  = 1568
	smallBytes = 700_000
)

func smallCopy(data []byte) ([]byte, error) {
	m, err := jpeg.Decode(bytes.NewReader(data))
	if err != nil {
		return nil, err
	}
	for side := smallSide; ; side = side * 3 / 4 {
		if data, err = encode(shrink(m, side)); err != nil || len(data) <= smallBytes || side < 400 {
			return data, err
		}
	}
}

func encode(m image.Image) ([]byte, error) {
	var b bytes.Buffer
	err := jpeg.Encode(&b, m, &jpeg.Options{Quality: 82})
	return b.Bytes(), err
}

// shrink averages every dot that lands in the same place, so small writing stays readable.
func shrink(m image.Image, side int) image.Image {
	from := m.Bounds()
	w, h := from.Dx(), from.Dy()
	if w <= side && h <= side {
		return m
	}
	nw, nh := side, max(1, h*side/w)
	if h > w {
		nw, nh = max(1, w*side/h), side
	}
	out := image.NewRGBA(image.Rect(0, 0, nw, nh))
	for y := range nh {
		y0, y1 := y*h/nh, (y+1)*h/nh
		for x := range nw {
			x0, x1 := x*w/nw, (x+1)*w/nw
			var r, g, b, n uint64
			for yy := y0; yy < y1; yy++ {
				for xx := x0; xx < x1; xx++ {
					cr, cg, cb, _ := m.At(from.Min.X+xx, from.Min.Y+yy).RGBA()
					r, g, b, n = r+uint64(cr), g+uint64(cg), b+uint64(cb), n+1
				}
			}
			out.SetRGBA(x, y, color.RGBA{uint8(r / n >> 8), uint8(g / n >> 8), uint8(b / n >> 8), 255})
		}
	}
	return out
}
