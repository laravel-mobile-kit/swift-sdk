<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\Model;

class Event extends Model
{
    use HasFactory;

    protected $fillable = ['title', 'description', 'starts_at', 'is_published'];

    /**
     * Mirrors the column default. Without it a freshly created event reports
     * `is_published` as null — the database fills it in, but the model in
     * memory never hears about it — while the same event fetched later says
     * true.
     */
    protected $attributes = ['is_published' => true];

    protected function casts(): array
    {
        return [
            'starts_at' => 'datetime',
            'is_published' => 'boolean',
        ];
    }
}
