<?php

namespace App\Models;

use Illuminate\Foundation\Auth\User as Authenticatable;

/**
 * The authenticated user, filled from the token's payload by the `jwt` guard (AppServiceProvider), never loaded or
 * saved: the data layer is plain SQL (App\Repositories).
 */
class User extends Authenticatable
{
    public $timestamps = false;
}
